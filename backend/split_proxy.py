"""Desktop lifecycle for the opt-in sing-box proxy."""
from __future__ import annotations

import json
import os
import platform
import secrets
import socket
import subprocess
import tempfile
import time
from functools import lru_cache
from pathlib import Path

import requests
from PySide6.QtCore import QBuffer, QFileInfo, QIODevice, QObject, Property, QProcess, QSettings, QTimer, QUrl, Signal, Slot
from PySide6.QtWidgets import QFileIconProvider

from .command_runner import CommandRunner
from .split_config import app_executable, build_config, install_release, normalize_rule, port_number


class SplitProxy(QObject):
    changed = Signal()
    rulesChanged = Signal()
    downloadProgress = Signal(int)

    def __init__(self, controller, directory: Path):
        super().__init__(controller)
        self._controller = controller
        self._directory = directory
        self._settings = QSettings("PyWarp", "App")
        self._runner = CommandRunner(self)
        self._engine = QProcess(self)
        if os.name == "nt" and hasattr(self._engine, "setCreateProcessArgumentsModifier"):
            self._engine.setCreateProcessArgumentsModifier(controller._hide_qprocess_window)
        self._engine.setProcessChannelMode(QProcess.MergedChannels)
        self._engine.readyReadStandardOutput.connect(self._read)
        self._engine.started.connect(self._started)
        self._engine.finished.connect(self._exited)
        self._engine.errorOccurred.connect(self._process_error)
        self.downloadProgress.connect(self._set_progress)
        self._process_output = ""
        self._config = None
        self._phase = "idle"
        self._progress = -1
        self._message = ""
        self._password = ""
        self._endpoint = ""
        self._active_addresses = []
        self._warp_port = ""
        self._stopping = False
        self._rules = []
        try:
            items = json.loads(self._settings.value("split_proxy/rules", "[]"))
        except (TypeError, ValueError):
            items = []
        if isinstance(items, list):
            for item in items[:64]:
                if not isinstance(item, dict) or not all(
                    isinstance(item.get(key), str) for key in ("kind", "value", "target")
                ):
                    continue
                try:
                    self._rules.append(normalize_rule(item["kind"], item["value"], item["target"]))
                except ValueError:
                    continue
        self._local_port = str(self._settings.value("split_proxy/port", "10808"))
        self._fallback = str(self._settings.value("split_proxy/fallback", "warp"))
        self._enabled = str(self._settings.value("split_proxy/enabled", "false")).lower() == "true"
        self._lan = None
        self._attempted_port = None
        self._closed = False
        self._uninstall_pending = False
        self._reconcile_timer = QTimer(self)
        self._reconcile_timer.setSingleShot(True)
        self._reconcile_timer.timeout.connect(self._reconcile)
        controller.stateChanged.connect(self._warp_changed)
        controller.settingsChanged.connect(self._warp_changed)
        controller.accountChanged.connect(self._warp_changed)
        controller.busyChanged.connect(self._warp_changed)
        self._queue_reconcile()

    @property
    def binary(self) -> Path:
        return self._directory / ("sing-box.exe" if os.name == "nt" else "sing-box")

    @Property(bool, notify=changed)
    def installed(self) -> bool:
        return self.binary.is_file()

    @Property(str, notify=changed)
    def phase(self) -> str:
        return self._phase

    @Property(bool, notify=changed)
    def enabled(self) -> bool:
        return self._enabled

    @Property(int, notify=changed)
    def progress(self) -> int:
        return self._progress

    @Property(str, notify=changed)
    def message(self) -> str:
        return self._message

    @Property(str, notify=changed)
    def localPort(self) -> str:
        return self._local_port

    @Property(str, notify=changed)
    def fallback(self) -> str:
        return self._fallback

    @Property(str, notify=changed)
    def lanPassword(self) -> str:
        return self._password

    @Property(str, notify=changed)
    def lanEndpoint(self) -> str:
        return self._endpoint

    @Property("QVariantList", notify=rulesChanged)
    def rules(self) -> list[dict]:
        return self._rules

    @Property(bool, notify=changed)
    def lanConfigured(self) -> bool:
        return self._lan is not None

    @Property(bool, notify=changed)
    def lanActive(self) -> bool:
        return self._phase == "running" and bool(self._endpoint)

    @Property(int, notify=changed)
    def lanPort(self) -> int:
        return self._lan[1] if self._lan else 0

    @Property(bool, notify=changed)
    def canRetry(self) -> bool:
        return self._phase == "idle" and self._attempted_port is not None and self._warp_ready()

    @Slot(QUrl, str, result=bool)
    def addAppRule(self, selection: QUrl, target: str) -> bool:
        try:
            path = app_executable(selection.toLocalFile())
        except (ValueError, OSError) as error:
            self._set(self._phase, str(error))
            return False
        return self.addRule("process_path", path, target)

    @Slot(str, result=str)
    def appIcon(self, path: str) -> str:
        return self._app_icon(path) if Path(path).is_file() else ""

    @staticmethod
    @lru_cache(maxsize=64)
    def _app_icon(path: str) -> str:
        executable = Path(path)
        if executable.parent.name == "MacOS" and executable.parent.parent.name == "Contents":
            bundle = executable.parent.parent.parent
            if bundle.suffix.lower() == ".app":
                executable = bundle
        icon = QFileIconProvider().icon(QFileInfo(str(executable))).pixmap(40, 40)
        buffer = QBuffer()
        if not icon.isNull() and buffer.open(QIODevice.WriteOnly) and icon.save(buffer, "PNG"):
            return "data:image/png;base64," + bytes(buffer.data().toBase64()).decode("ascii")
        return ""

    @Slot()
    def retry(self) -> None:
        if self._enabled and self._phase == "idle":
            if not self.installed:
                self.install()
            else:
                self._message = ""
                self._reload()

    def _set_progress(self, value: int) -> None:
        if self._phase == "installing":
            self._progress = value
            self.changed.emit()

    def _set(self, phase: str, message: str) -> None:
        self._phase, self._message = phase, message
        self.changed.emit()

    @Slot(bool)
    def setEnabled(self, enabled: bool) -> None:
        if (self._closed or self._uninstall_pending or self._phase == "stopping"
                or (enabled and self._controller.managedAccount)):
            return
        self._enabled = enabled
        self._settings.setValue("split_proxy/enabled", enabled)
        self._attempted_port = None
        self._message = ""
        if not enabled:
            self._lan = None
            self.stop()
        elif not self.installed:
            self.install()
        self.changed.emit()
        self._queue_reconcile()

    @Slot()
    def install(self) -> None:
        if self._phase != "idle" or self._uninstall_pending:
            return
        self._progress = -1
        self._set("installing", "Downloading and verifying the official sing-box release…")

        def fetch():
            with requests.Session() as session:
                return install_release(session, self._directory, platform.system(),
                                       platform.machine(), self.downloadProgress.emit)

        def installed(_):
            self._set("idle", "")
            self._queue_reconcile()

        def failed(message):
            self._enabled = False
            self._settings.setValue("split_proxy/enabled", False)
            self._set("idle", message)

        self._runner.run_task(fetch, on_success=installed, on_error=failed)

    @Slot()
    def uninstall(self) -> None:
        if (self._closed or self._uninstall_pending or not self.installed
                or self._phase not in ("idle", "starting", "running")):
            return
        self._uninstall_pending = True
        self._enabled = False
        self._settings.setValue("split_proxy/enabled", False)
        self._settings.sync()
        self._reconcile_timer.stop()
        self._attempted_port = None
        self._lan = None
        if self._phase in ("starting", "running"):
            self.stop()
        else:
            self._finish_uninstall()

    def _finish_uninstall(self) -> None:
        self._cleanup()
        self._uninstall_pending = False
        try:
            self.binary.unlink(missing_ok=True)
        except OSError as error:
            self._set("idle", f"Could not uninstall sing-box: {error.strerror or error}")
            return
        self._set("idle", "sing-box uninstalled. Your rules and proxy settings were kept.")

    def _save_rules(self, rules: list[dict], message: str = "") -> bool:
        self._settings.setValue("split_proxy/rules", json.dumps(rules))
        # Commit immediately rather than relying on the event loop or shutdown.
        self._settings.sync()
        if self._settings.status() != QSettings.Status.NoError:
            self._settings.setValue("split_proxy/rules", json.dumps(self._rules))
            self._set(self._phase, "Could not save routing rules. Check that PyWarp’s settings are writable.")
            return False
        self._rules = rules
        self._message = message
        self.rulesChanged.emit()
        self.changed.emit()
        self._reload()
        return True

    @Slot(str, str, str, result=bool)
    def addRule(self, kind: str, value: str, target: str) -> bool:
        if self._closed or self._phase not in ("idle", "running"):
            self._set(self._phase, "The proxy is updating. Try adding the rule again in a moment.")
            return False
        try:
            if len(self._rules) >= 64:
                raise ValueError("A maximum of 64 rules is supported.")
            rule = normalize_rule(kind, value, target)
            if rule in self._rules:
                raise ValueError("This rule already exists.")
        except ValueError as error:
            self._set(self._phase, str(error))
            return False
        return self._save_rules([*self._rules, rule], "Rule added. The first matching rule wins.")

    @Slot(int)
    def deleteRule(self, index: int) -> None:
        if self._phase in ("idle", "running") and 0 <= index < len(self._rules):
            self._save_rules(self._rules[:index] + self._rules[index + 1:])

    @Slot(int, int)
    def moveRule(self, index: int, step: int) -> None:
        other = index + step
        if self._phase in ("idle", "running") and 0 <= index < len(self._rules) and 0 <= other < len(self._rules):
            rules = self._rules.copy()
            rules[index], rules[other] = rules[other], rules[index]
            self._save_rules(rules)

    def _warp_ready(self) -> bool:
        return (self._enabled and not self._closed
                and self._controller.mode == "proxy" and self._controller.connected
                and not self._controller.managedAccount)

    def _queue_reconcile(self) -> None:
        if not self._closed and not self._reconcile_timer.isActive():
            self._reconcile_timer.start(150)

    def _warp_changed(self) -> None:
        if not self._warp_ready():
            self._attempted_port = None
            had_lan = self._lan is not None
            self._lan = None
            if self._phase in ("starting", "running"):
                self.stop()
            elif had_lan:
                self.changed.emit()
        elif self._phase in ("starting", "running") and self._controller.proxyPort != self._warp_port:
            self._attempted_port = None
            self.stop()
        else:
            self._queue_reconcile()

    def _reconcile(self) -> None:
        port = self._controller.proxyPort
        if (self._phase == "idle" and self.installed and self._warp_ready()
                and not self._controller.busy and self._attempted_port != port):
            self._attempted_port = port
            self._start()

    def _reload(self) -> None:
        self._attempted_port = None
        if self._phase == "running":
            self.stop()
        else:
            self._queue_reconcile()

    @Slot(str, str, bool, str, str)
    def saveOptions(self, local_port: str, fallback: str, share: bool, address: str, share_port: str) -> None:
        if self._phase not in ("idle", "running"):
            return
        try:
            if share and not self._warp_ready():
                raise ValueError("Connect WARP in Proxy mode before sharing on your LAN.")
            lan = (address.strip(), port_number(share_port),
                   self._lan[2] if self._lan else secrets.token_urlsafe(18)) if share else None
            build_config(self._controller.proxyPort, local_port, self._rules, fallback, lan)
        except ValueError as error:
            self._set(self._phase, str(error))
            return
        self._lan = lan
        self._local_port, self._fallback = str(port_number(local_port)), fallback
        self._settings.setValue("split_proxy/port", self._local_port)
        self._settings.setValue("split_proxy/fallback", self._fallback)
        self._set(self._phase, "")
        self._reload()

    def _start(self) -> None:
        try:
            self._warp_port = self._controller.proxyPort
            config = build_config(self._warp_port, self._local_port, self._rules, self._fallback, self._lan)
            self._config = tempfile.TemporaryDirectory(prefix="pywarp-split-")
            path = Path(self._config.name) / "config.json"
            path.write_text(json.dumps(config), encoding="utf-8")
        except (ValueError, OSError) as error:
            self._cleanup()
            self._set("idle", str(error))
            return
        self._active_addresses = [(entry["listen"], entry["listen_port"]) for entry in config["inbounds"]]
        self._password = self._lan[2] if self._lan else ""
        self._endpoint = f"{self._lan[0]}:{self._lan[1]}" if self._lan else ""
        self._stopping = False
        self._process_output = ""
        self._set("starting", "Checking the routing configuration…")

        def check():
            port = config["outbounds"][0]["server_port"]
            # WARP may report Connected before its SOCKS listener has bound.
            for attempt in range(5):
                try:
                    with socket.create_connection(("127.0.0.1", port), timeout=0.75) as upstream:
                        upstream.sendall(b"\x05\x01\x00")
                        with upstream.makefile("rb") as reply:
                            if reply.read(2) != b"\x05\x00":
                                raise ValueError(f"127.0.0.1:{port} did not accept WARP's SOCKS5 greeting.")
                    break
                except OSError as error:
                    if attempt == 4:
                        raise ValueError(f"WARP's SOCKS5 proxy did not respond at 127.0.0.1:{port}. Check the port in Traffic mode.") from error
                    time.sleep(0.25)
            for address in self._active_addresses:
                with socket.socket() as probe:
                    if os.name != "nt":
                        # Match sing-box's listener behavior after a reconnect.
                        probe.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
                    try:
                        probe.bind(address)
                    except OSError as error:
                        raise ValueError(f"Cannot bind {address[0]}:{address[1]}. Check the local address and port.") from error
            result = subprocess.run([str(self.binary), "check", "-c", str(path)],
                                    capture_output=True, text=True, timeout=10,
                                    creationflags=0x08000000 if os.name == "nt" else 0)
            if result.returncode:
                raise ValueError(result.stderr.strip() or "sing-box rejected the configuration.")
            return str(path)

        def launch(path_value):
            if (self._stopping or not self._warp_ready()
                    or self._warp_port != self._controller.proxyPort):
                self._fail("Proxy router stopped.")
                return
            self._engine.setProgram(str(self.binary))
            self._engine.setArguments(["run", "-c", str(path_value)])
            self._engine.start()

        self._runner.run_task(check, on_success=launch, on_error=self._fail)

    def _started(self) -> None:
        self._startup_deadline = time.monotonic() + 3
        QTimer.singleShot(150, self._check_listeners)

    def _check_listeners(self) -> None:
        if self._phase != "starting" or self._stopping:
            return
        # Short loopback probes confirm that both configured listeners are up.
        try:
            for address in self._active_addresses:
                with socket.create_connection(address, timeout=0.08):
                    pass
        except OSError:
            if time.monotonic() < self._startup_deadline:
                QTimer.singleShot(150, self._check_listeners)
            else:
                self._stopping = True
                self._message = "The proxy listener did not become ready."
                self._engine.kill()
            return
        self._set("running", "")

    def _read(self) -> None:
        self._process_output = (self._process_output + bytes(
            self._engine.readAllStandardOutput()).decode(errors="replace"))[-4096:]

    def _cleanup(self) -> None:
        if self._config:
            self._config.cleanup()
            self._config = None
        self._password = self._endpoint = ""

    def _fail(self, message: str) -> None:
        if self._uninstall_pending:
            self._finish_uninstall()
            return
        message = message.replace(self._password, "[hidden]") if self._password else message
        self._cleanup()
        self._set("idle", message[-600:])
        self._queue_reconcile()

    def _exited(self, *_args) -> None:
        self._read()
        self._fail(self._message if self._stopping else self._process_output.strip() or "sing-box exited.")

    def _process_error(self, error) -> None:
        if error == QProcess.FailedToStart:
            self._fail(self._engine.errorString())

    @Slot()
    def stop(self) -> None:
        if self._phase not in ("starting", "running"):
            return
        self._stopping = True
        self._set("stopping", "Uninstalling sing-box…" if self._uninstall_pending else "Proxy router stopped.")
        if self._engine.state() != QProcess.NotRunning:
            self._engine.kill()

    @Slot()
    def shutdown(self) -> None:
        self._closed = True
        self._reconcile_timer.stop()
        self.stop()
        if self._engine.state() != QProcess.NotRunning:
            self._engine.waitForFinished(1500)
        self._cleanup()
