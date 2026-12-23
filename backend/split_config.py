"""Configuration and verified release installation for PyWarp's proxy router."""
from __future__ import annotations

import hashlib
import ipaddress
import os
import plistlib
import re
import shutil
import tarfile
import tempfile
import zipfile
from pathlib import Path


RULE_KINDS = {
    "domain", "domain_suffix", "domain_keyword", "ip_cidr", "source_ip_cidr",
    "port", "port_range", "process_name", "process_path", "network",
}
LAN_NETWORKS = tuple(map(ipaddress.ip_network, ("10.0.0.0/8", "172.16.0.0/12", "192.168.0.0/16")))
RELEASES = "https://api.github.com/repos/SagerNet/sing-box/releases/latest"
MAX_ARCHIVE = 128 * 1024 * 1024


def port_number(value: str) -> int:
    if not re.fullmatch(r"[0-9]{1,5}", str(value)) or not 1 <= int(value) <= 65535:
        raise ValueError("Enter a port between 1 and 65535.")
    return int(value)


def app_executable(selection: str) -> str:
    path = Path(selection)
    if path.suffix.lower() == ".app" and path.is_dir():
        try:
            with (path / "Contents/Info.plist").open("rb") as file:
                name = plistlib.load(file).get("CFBundleExecutable")
        except (OSError, ValueError, plistlib.InvalidFileException) as error:
            raise ValueError("Could not find the executable inside this app.") from error
        if not isinstance(name, str) or name in ("", ".", "..") or Path(name).name != name:
            raise ValueError("Could not find the executable inside this app.")
        path = path / "Contents/MacOS" / name
    if not path.is_file() or path.suffix.lower() in (".desktop", ".lnk"):
        raise ValueError("Choose the actual executable, not a shortcut.")
    if os.name != "nt" and not os.access(path, os.X_OK):
        raise ValueError("The selected file is not executable.")
    return str(path.resolve())


def normalize_rule(kind: str, value: str, target: str) -> dict:
    value = value.strip()
    if kind not in RULE_KINDS or target not in ("warp", "direct"):
        raise ValueError("Choose a supported matcher and route.")
    if not value or len(value) > 512 or any(ord(char) < 32 for char in value):
        raise ValueError("Enter one valid rule value.")
    if kind in ("ip_cidr", "source_ip_cidr"):
        value = str(ipaddress.ip_network(value, strict=False))
    elif kind == "port":
        value = str(port_number(value))
    elif kind == "port_range":
        start, separator, end = value.partition(":")
        if not separator or port_number(start) > port_number(end):
            raise ValueError("Enter a port range such as 8000:9000.")
        value = f"{port_number(start)}:{port_number(end)}"
    elif kind in ("domain", "domain_suffix"):
        value = value.strip(".").encode("idna").decode().lower()
        if not re.fullmatch(r"[a-z0-9-]+(?:\.[a-z0-9-]+)*", value):
            raise ValueError("Enter a hostname without a scheme, port, or wildcard.")
    elif kind == "network" and value not in ("tcp", "udp"):
        raise ValueError("Enter tcp or udp.")
    elif kind == "process_path" and not os.path.isabs(value):
        raise ValueError("Enter the full executable path.")
    elif kind == "process_name" and ("/" in value or "\\" in value):
        raise ValueError("Enter an executable name, not a path.")
    return {"kind": kind, "value": value, "target": target}


def build_config(warp_port: int, local_port: int, rules: list[dict],
                 fallback: str, lan: tuple[str, int, str] | None = None) -> dict:
    warp_port, local_port = map(port_number, (warp_port, local_port))
    if fallback not in ("warp", "direct"):
        raise ValueError("Choose a default route.")
    if warp_port == local_port:
        raise ValueError("The local listener must use a different port from WARP.")
    inbounds = [{"type": "mixed", "tag": "local", "listen": "127.0.0.1", "listen_port": local_port}]
    if lan:
        address, share_port, password = lan
        address = ipaddress.IPv4Address(address)
        share_port = port_number(share_port)
        if not any(address in network for network in LAN_NETWORKS):
            raise ValueError("Use this computer's private LAN IPv4 address.")
        if share_port == warp_port or not password:
            raise ValueError("Use a different port from WARP and require LAN authentication.")
        inbounds.append({"type": "mixed", "tag": "lan", "listen": str(address),
                         "listen_port": share_port, "users": [{"username": "pywarp", "password": password}]})
    # Do not let client rules send a proxy request back into either proxy.
    # This only affects inbound client requests, not sing-box's outbound dial.
    route = [{
        "type": "logical", "mode": "and", "action": "reject", "rules": [
            {"port": [warp_port, local_port]},
            {"type": "logical", "mode": "or", "rules": [
                {"ip_cidr": ["127.0.0.0/8", "::1/128", "0.0.0.0/32", "::ffff:127.0.0.0/104"]},
                {"domain_suffix": ["localhost"]},
            ]},
        ],
    }]
    if lan:
        route.append({"ip_cidr": [f"{address}/32"], "port": [share_port], "action": "reject"})
    for item in rules:
        match = normalize_rule(**item)
        kind, value = match["kind"], match["value"]
        entry = {kind: [int(value) if kind == "port" else value],
                 "action": "route", "outbound": match["target"]}
        if kind.startswith("process_"):
            entry["inbound"] = ["local"]
        route.append(entry)
    return {
        "log": {"level": "warn"}, "inbounds": inbounds,
        "outbounds": [
            {"type": "socks", "tag": "warp", "server": "127.0.0.1",
             "server_port": warp_port, "version": "5"},
            {"type": "direct", "tag": "direct"},
        ],
        "route": {"rules": route, "final": fallback},
    }


def release_asset(metadata: dict, system: str, machine: str) -> tuple[str, str, str]:
    os_target = {"Windows": "windows", "Linux": "linux", "Darwin": "darwin"}.get(system)
    arch = {"amd64": "amd64", "x86_64": "amd64", "arm64": "arm64", "aarch64": "arm64"}.get(machine.lower())
    tag = metadata.get("tag_name", "")
    if not os_target or not arch:
        raise ValueError("No managed sing-box installer for this OS and architecture.")
    if not re.fullmatch(r"v\d+\.\d+\.\d+", tag):
        raise ValueError("The upstream release is not a stable version.")
    suffix = ".zip" if system == "Windows" else ".tar.gz"
    stem = f"sing-box-{tag[1:]}-{os_target}-{arch}"
    names = [stem + suffix]
    if system == "Linux":
        names.append(stem + "-glibc" + suffix)
    assets = {item.get("name"): item for item in metadata.get("assets", [])}
    for name in names:
        item = assets.get(name, {})
        url = f"https://github.com/SagerNet/sing-box/releases/download/{tag}/{name}"
        digest = re.fullmatch(r"sha256:([a-f0-9]{64})", item.get("digest") or "")
        if digest and item.get("browser_download_url") == url:
            return name, url, digest[1]
    raise ValueError("No official archive with a SHA-256 digest was found for this platform.")


def install_release(session, root: Path, system: str, machine: str, progress) -> Path:
    root.mkdir(parents=True, exist_ok=True, mode=0o700)
    response = session.get(RELEASES, timeout=15)
    response.raise_for_status()
    name, url, expected = release_asset(response.json(), system, machine)
    executable = "sing-box.exe" if system == "Windows" else "sing-box"
    with tempfile.TemporaryDirectory(dir=root) as temp:
        archive = Path(temp) / name
        digest = hashlib.sha256()
        with session.get(url, stream=True, timeout=(10, 30)) as download, archive.open("wb") as file:
            download.raise_for_status()
            total = int(download.headers.get("Content-Length") or 0)
            received = 0
            for chunk in download.iter_content(256 * 1024):
                received += len(chunk)
                if received > MAX_ARCHIVE:
                    raise ValueError("The sing-box download is larger than expected.")
                digest.update(chunk)
                file.write(chunk)
                progress(min(95, received * 95 // total) if total else 0)
        progress(96)
        if digest.hexdigest() != expected:
            raise ValueError("The archive checksum did not match. Nothing was installed.")
        progress(98)
        binary = Path(temp) / executable
        # Stream only the expected executable; do not extract archive paths.
        member_name = f"{name.removesuffix('.zip').removesuffix('.tar.gz')}/{executable}"
        if name.endswith(".zip"):
            with zipfile.ZipFile(archive) as source:
                member = source.getinfo(member_name)
                if not 0 < member.file_size <= MAX_ARCHIVE:
                    raise ValueError("Invalid sing-box executable size.")
                with source.open(member) as stream, binary.open("wb") as output:
                    shutil.copyfileobj(stream, output)
        else:
            with tarfile.open(archive, "r:gz") as source:
                member = source.getmember(member_name)
                if not member.isfile() or not 0 < member.size <= MAX_ARCHIVE:
                    raise ValueError("Invalid sing-box archive member.")
                with source.extractfile(member) as stream, binary.open("wb") as output:
                    shutil.copyfileobj(stream, output)
        binary.chmod(0o700)
        binary.replace(root / executable)
    progress(100)
    return root / executable
