import QtQuick
import QtQuick.Controls
import QtQuick.Dialogs
import QtQuick.Layouts
import "../theme"

Panel {
    id: root
    Layout.fillWidth: true
    LayoutMirroring.enabled: I18n.rtl
    LayoutMirroring.childrenInherit: true
    padding: 16
    property bool optionsExpanded: false
    property bool manualRules: false
    readonly property Item tourHeader: splitHeader
    readonly property bool mutable: SplitProxy.phase === "idle" || running
    readonly property bool running: SplitProxy.phase === "running"
    readonly property bool warpReady: AppController.mode === "proxy"
        && AppController.connected && !AppController.managedAccount
    readonly property var matchers: [
        ["domain", I18n.warp("Exact domain"), "example.com"],
        ["domain_suffix", I18n.warp("Domain suffix"), "example.com"],
        ["domain_keyword", I18n.warp("Domain keyword"), "example"],
        ["ip_cidr", I18n.warp("Destination IP / CIDR"), "192.0.2.0/24"],
        ["source_ip_cidr", I18n.warp("Client IP / CIDR"), "192.168.1.0/24"],
        ["port", I18n.warp("Destination port"), "443"],
        ["port_range", I18n.warp("Destination port range"), "8000:9000"],
        ["process_name", I18n.warp("App executable name"), "firefox"],
        ["process_path", I18n.warp("App executable path"), I18n.warp("Full path to executable")],
        ["network", I18n.warp("Transport"), "tcp"]
    ]

    function kindLabel(kind) {
        for (const matcher of matchers) {
            if (matcher[0] === kind)
                return matcher[1]
        }
        return kind
    }

    function appName(path) {
        const parts = path.replace(/\\/g, "/").split("/")
        const bundle = parts.findIndex((part, i) => /\.app$/i.test(part) && parts[i + 1] === "Contents")
        return (bundle >= 0 ? parts[bundle] : parts[parts.length - 1]).replace(/\.(exe|app)$/i, "")
    }

    component RuleIcon: Rectangle {
        property string kind: ""
        property string value: ""
        implicitWidth: 30
        implicitHeight: 30
        radius: 8
        color: Theme.accentFaint
        LineIcon {
            anchors.centerIn: parent
            width: 17
            height: 17
            name: parent.kind.indexOf("process_") === 0 ? "overview"
                : parent.kind.indexOf("domain") === 0 ? "network" : "advanced"
            iconColor: Theme.accent
            visible: nativeIcon.status !== Image.Ready
        }
        Image {
            id: nativeIcon
            anchors.centerIn: parent
            width: 22
            height: 22
            source: parent.kind === "process_path" && parent.value ? SplitProxy.appIcon(parent.value) : ""
            fillMode: Image.PreserveAspectFit
        }
    }

    component SplitDialog: Dialog {
        id: dialog
        parent: Overlay.overlay
        anchors.centerIn: parent
        width: Math.min(root.width - 16, parent ? parent.width - 24 : 440, 440)
        modal: true
        focus: true
        padding: 16
        spacing: 12
        closePolicy: Popup.CloseOnEscape
        background: Rectangle {
            color: Theme.surface
            border.color: Theme.borderBright
            radius: Theme.radius
        }
        header: Text {
            LayoutMirroring.enabled: I18n.rtl
            text: dialog.title
            textFormat: Text.PlainText
            color: Theme.text
            font.pixelSize: 18
            font.weight: Font.DemiBold
            wrapMode: Text.Wrap
            horizontalAlignment: Text.AlignLeft
            leftPadding: 16
            rightPadding: 16
            topPadding: 16
        }
    }

    component SplitToolTip: ToolTip {
        id: tip
        delay: 450
        padding: 8
        width: Math.min(300, tipLabel.implicitWidth + leftPadding + rightPadding)
        background: Rectangle {
            color: Theme.surfaceBright
            border.color: Theme.borderBright
            radius: Theme.radiusSmall
        }
        contentItem: Text {
            id: tipLabel
            text: tip.text
            textFormat: Text.PlainText
            color: Theme.text
            font.pixelSize: 14
            wrapMode: Text.WrapAtWordBoundaryOrAnywhere
        }
    }

    component RuleMenuItem: AbstractButton {
        id: action
        property string symbol: "overview"
        implicitWidth: implicitContentWidth + leftPadding + rightPadding
        implicitHeight: 44
        padding: 7
        leftPadding: 10
        rightPadding: 10
        hoverEnabled: true
        focusPolicy: Qt.StrongFocus
        background: Rectangle {
            radius: 7
            color: action.enabled && (action.hovered || action.activeFocus)
                ? Theme.surfaceHover : "transparent"
            border.color: action.activeFocus ? Theme.accent : "transparent"
        }
        contentItem: RowLayout {
            LayoutMirroring.enabled: I18n.rtl
            LayoutMirroring.childrenInherit: true
            spacing: 8
            LineIcon {
                Layout.preferredWidth: 16
                Layout.preferredHeight: 16
                name: action.symbol
                iconColor: action.enabled ? Theme.text : Theme.textMuted
            }
            Text {
                Layout.fillWidth: true
                text: action.text
                textFormat: Text.PlainText
                horizontalAlignment: Text.AlignLeft
                color: action.enabled ? Theme.text : Theme.textMuted
                font.pixelSize: 14
                elide: Text.ElideRight
            }
        }
    }

    SplitDialog {
        id: ruleDetails
        objectName: "splitRuleDetails"
        property var rule: ({ kind: "", value: "", target: "" })
        property Item trigger
        title: I18n.warp("Rule details")
        onOpened: closeDetails.forceActiveFocus()
        onClosed: {
            if (trigger && trigger.visible)
                trigger.forceActiveFocus()
        }
        contentItem: ColumnLayout {
            LayoutMirroring.enabled: I18n.rtl
            LayoutMirroring.childrenInherit: true
            spacing: 12
            RowLayout {
                RuleIcon { kind: ruleDetails.rule.kind; value: ruleDetails.rule.value }
                Text {
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    text: ruleDetails.rule.kind === "process_path" ? I18n.technical(root.appName(ruleDetails.rule.value))
                        : root.kindLabel(ruleDetails.rule.kind)
                    textFormat: Text.PlainText
                    color: Theme.text
                    font.pixelSize: 16
                    font.weight: Font.DemiBold
                    horizontalAlignment: Text.AlignLeft
                    elide: Text.ElideRight
                }
            }
            Text {
                Layout.fillWidth: true
                text: I18n.warp("Route: %1").arg(ruleDetails.rule.target === "direct"
                    ? I18n.warp("Direct (bypass WARP)") : I18n.warp("Through WARP"))
                horizontalAlignment: Text.AlignLeft
                color: Theme.textMuted
                wrapMode: Text.Wrap
                font.pixelSize: 14
            }
            TextArea {
                objectName: "splitRuleDetailValue"
                Layout.fillWidth: true
                LayoutMirroring.enabled: false
                horizontalAlignment: Text.AlignLeft
                readOnly: true
                selectByMouse: true
                padding: 10
                Accessible.name: root.kindLabel(ruleDetails.rule.kind)
                text: ruleDetails.rule.value
                textFormat: TextEdit.PlainText
                wrapMode: TextEdit.Wrap
                color: Theme.text
                selectionColor: Theme.accentSoft
                selectedTextColor: Theme.text
                font.pixelSize: 14
                background: Rectangle {
                    color: Theme.surfaceRaised
                    border.color: parent.activeFocus ? Theme.accent : Theme.border
                    radius: Theme.radiusSmall
                }
            }
            Rectangle { Layout.fillWidth: true; implicitHeight: 1; color: Theme.border }
            RowLayout {
                Layout.fillWidth: true
                Item { Layout.fillWidth: true }
                AppButton {
                    id: closeDetails
                    objectName: "splitRuleDetailsClose"
                    text: I18n.t("close", "Close")
                    implicitHeight: 44
                    font.pixelSize: 14
                    onClicked: ruleDetails.close()
                }
            }
        }
    }

    FileDialog {
        id: appPicker
        objectName: "splitAppPicker"
        property string targetRoute: "warp"
        title: I18n.warp("Choose an application executable")
        fileMode: FileDialog.OpenFile
        nameFilters: Qt.platform.os === "windows"
            ? [I18n.warp("Applications (*.exe)"), I18n.warp("All files (*)")] : [I18n.warp("All files (*)")]
        onAccepted: {
            if (SplitProxy.addAppRule(selectedFile, targetRoute))
                Qt.callLater(() => ruleList.positionViewAtEnd())
        }
    }

    SplitDialog {
        id: removeEngine
        title: I18n.warp("Uninstall sing-box?")
        onOpened: cancelRemoval.forceActiveFocus()
        onClosed: if (removeButton.visible) removeButton.forceActiveFocus()
        contentItem: ColumnLayout {
            LayoutMirroring.enabled: I18n.rtl
            LayoutMirroring.childrenInherit: true
            spacing: 12
            Text {
                Layout.fillWidth: true
                text: I18n.warp("This stops Advanced split tunnel and removes PyWarp’s copy of sing-box. WARP and your saved rules are kept.")
                color: Theme.text
                font.pixelSize: 14
                wrapMode: Text.Wrap
                horizontalAlignment: Text.AlignLeft
            }
            RowLayout {
                Layout.fillWidth: true
                Item { Layout.fillWidth: true }
                AppButton {
                    id: cancelRemoval
                    implicitHeight: 44
                    text: I18n.t("cancel", "Cancel")
                    font.pixelSize: 14
                    onClicked: removeEngine.close()
                }
                AppButton {
                    implicitHeight: 44
                    text: I18n.warp("Uninstall")
                    font.pixelSize: 14
                    danger: true
                    onClicked: {
                        removeEngine.close()
                        SplitProxy.uninstall()
                    }
                }
            }
        }
    }

    RowLayout {
        id: splitHeader
        Layout.fillWidth: true
        ColumnLayout {
            Layout.fillWidth: true
            spacing: 3
            Text {
                Layout.fillWidth: true
                text: I18n.warp("Advanced split tunnel")
                color: Theme.text
                font.pixelSize: 16
                font.weight: Font.DemiBold
                wrapMode: Text.Wrap
            }
            Text {
                Layout.fillWidth: true
                text: root.running ? I18n.warp("Active · %1").arg(I18n.technical("127.0.0.1:" + SplitProxy.localPort))
                    : AppController.managedAccount ? I18n.warp("Unavailable for managed WARP profiles")
                    : SplitProxy.phase === "installing" ? I18n.warp("Setting up sing-box…")
                    : SplitProxy.phase === "starting" ? I18n.warp("Starting automatically…")
                    : SplitProxy.phase === "stopping" ? I18n.warp("Updating the listener…")
                    : SplitProxy.canRetry ? I18n.warp("Could not start the listener")
                    : SplitProxy.enabled && !SplitProxy.installed ? I18n.warp("sing-box needs to be installed")
                    : SplitProxy.enabled ? I18n.warp("Enabled · starts when WARP connects in Proxy mode")
                    : SplitProxy.installed ? I18n.warp("Off · sing-box installed")
                    : I18n.warp("Off · enabling downloads sing-box")
                color: root.running ? Theme.success : Theme.textMuted
                font.pixelSize: 14
                wrapMode: Text.Wrap
                textFormat: Text.PlainText
            }
        }
        AppButton {
            implicitHeight: 44
            primary: !SplitProxy.enabled
            text: SplitProxy.enabled ? I18n.warp("Disable")
                : SplitProxy.installed ? I18n.warp("Enable") : I18n.warp("Install & enable")
            Accessible.name: text + " · " + I18n.warp("Advanced split tunnel")
            enabled: SplitProxy.phase !== "installing" && SplitProxy.phase !== "stopping"
                && (SplitProxy.enabled || !AppController.managedAccount)
            onClicked: {
                root.optionsExpanded = false
                SplitProxy.setEnabled(!SplitProxy.enabled)
            }
        }
        AppButton {
            id: removeButton
            visible: SplitProxy.installed
            implicitHeight: 44
            text: I18n.warp("Uninstall")
            Accessible.name: I18n.warp("Uninstall sing-box")
            enabled: SplitProxy.phase !== "installing" && SplitProxy.phase !== "stopping"
            onClicked: removeEngine.open()
        }
    }

    ColumnLayout {
        visible: SplitProxy.enabled || SplitProxy.phase === "installing"
            || SplitProxy.installed || SplitProxy.message.length > 0 || SplitProxy.rules.length > 0
        Layout.fillWidth: true
        spacing: 12

        Rectangle {
            Layout.fillWidth: true
            visible: SplitProxy.phase === "installing"
            radius: 12
            implicitHeight: installBody.implicitHeight + 24
            color: Theme.accentFaint
            border.color: Theme.border
            ColumnLayout {
                id: installBody
                anchors.fill: parent
                anchors.margins: 12
                spacing: 8
                RowLayout {
                    Layout.fillWidth: true
                    Text {
                        Layout.fillWidth: true
                        text: SplitProxy.progress < 0 ? I18n.warp("Finding the official release")
                            : SplitProxy.progress < 96 ? I18n.warp("Downloading sing-box")
                            : SplitProxy.progress < 98 ? I18n.warp("Verifying download")
                            : I18n.warp("Installing engine")
                        wrapMode: Text.Wrap
                        color: Theme.text
                        font.pixelSize: 14
                        font.weight: Font.DemiBold
                    }
                    Text {
                        visible: SplitProxy.progress > 0 && SplitProxy.progress < 96
                        text: Math.round(SplitProxy.progress * 100 / 95) + "%"
                        color: Theme.text
                        font.pixelSize: 14
                    }
                }
                ProgressBar {
                    id: installProgress
                    Layout.fillWidth: true
                    implicitHeight: 10
                    from: 0
                    to: 100
                    indeterminate: SplitProxy.progress <= 0
                    value: Math.max(0, SplitProxy.progress)
                    Accessible.name: I18n.warp("sing-box installation progress")
                    background: Rectangle {
                        radius: height / 2
                        color: Theme.surfaceBright
                        border.color: Theme.border
                    }
                    contentItem: Item {
                        Rectangle {
                            width: parent.width * (installProgress.indeterminate ? 0.16 : installProgress.position)
                            height: parent.height
                            anchors.left: parent.left
                            radius: height / 2
                            gradient: Gradient {
                                orientation: Gradient.Horizontal
                                GradientStop { position: 0; color: Theme.accent }
                                GradientStop { position: 1; color: Theme.accentHover }
                            }
                        }
                    }
                }
            }
        }

        Text {
            visible: SplitProxy.enabled && SplitProxy.installed
            Layout.fillWidth: true
            text: root.running
                ? I18n.warp("In your app’s proxy settings, use %1 (HTTP or SOCKS5).").arg(I18n.technical("127.0.0.1:" + SplitProxy.localPort))
                : I18n.warp("Choose Proxy mode in Connection, then connect WARP. No separate start step is needed.")
            color: Theme.textMuted
            font.pixelSize: 14
            wrapMode: Text.Wrap
        }
        Rectangle { visible: SplitProxy.enabled && SplitProxy.installed; Layout.fillWidth: true; height: 1; color: Theme.border }
        Text {
            visible: SplitProxy.installed || SplitProxy.rules.length > 0
            text: I18n.warp("Routing rules")
            color: Theme.text
            font.pixelSize: 14
            font.weight: Font.DemiBold
        }
        Text {
            visible: SplitProxy.enabled && SplitProxy.installed
            Layout.fillWidth: true
            text: I18n.warp("Only apps using this proxy are affected. The first matching rule wins.")
            color: Theme.textMuted
            font.pixelSize: 14
            wrapMode: Text.Wrap
        }
        GridLayout {
            id: ruleToolbar
            visible: SplitProxy.enabled && SplitProxy.installed
            Layout.fillWidth: true
            readonly property real buttonWidth: Math.max(addApp.implicitWidth, customRule.implicitWidth)
            readonly property real buttonsWidth: 2 * buttonWidth + columnSpacing
            readonly property real routeWidth: appRoute.implicitContentWidth + appRoute.leftPadding + appRoute.rightPadding
            columns: width >= routeWidth + buttonsWidth + columnSpacing ? 3
                : width >= buttonsWidth ? 2 : 1
            columnSpacing: 8
            rowSpacing: 8
            enabled: root.mutable
            StyledComboBox {
                id: appRoute
                objectName: "splitAppRoute"
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                Layout.columnSpan: ruleToolbar.columns === 2 ? 2 : 1
                implicitHeight: 44
                font.pixelSize: 14
                implicitContentWidthPolicy: ComboBox.WidestText
                model: [I18n.warp("Through WARP"), I18n.warp("Direct")]
                Accessible.name: I18n.warp("Route for selected application")
            }
            AppButton {
                id: addApp
                objectName: "splitAddAppButton"
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                Layout.preferredWidth: ruleToolbar.buttonWidth
                implicitHeight: 44
                font.pixelSize: 14
                primary: true
                text: I18n.warp("Add app")
                onClicked: {
                    appPicker.targetRoute = appRoute.currentIndex === 1 ? "direct" : "warp"
                    appPicker.open()
                }
            }
            AppButton {
                id: customRule
                objectName: "splitCustomRuleButton"
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                Layout.preferredWidth: ruleToolbar.buttonWidth
                implicitHeight: 44
                font.pixelSize: 14
                text: root.manualRules ? I18n.warp("Hide custom rules") : I18n.warp("Add custom rule")
                onClicked: root.manualRules = !root.manualRules
            }
        }
        GridLayout {
            visible: SplitProxy.enabled && SplitProxy.installed && root.manualRules
            Layout.fillWidth: true
            columns: width >= 600 ? 4 : 2
            enabled: root.mutable
            StyledComboBox {
                id: matcher
                Layout.fillWidth: true
                implicitHeight: 44
                model: root.matchers.map(item => item[1])
                Accessible.name: I18n.warp("Rule matcher")
            }
            StyledTextField {
                id: ruleValue
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                implicitHeight: 44
                placeholderText: root.matchers[Math.max(0, matcher.currentIndex)][2]
                Accessible.name: I18n.warp("Rule value")
            }
            StyledComboBox {
                id: ruleRoute
                Layout.fillWidth: true
                implicitHeight: 44
                model: [I18n.warp("Through WARP"), I18n.warp("Direct (bypass WARP)")]
                Accessible.name: I18n.warp("Route for matching traffic")
            }
            AppButton {
                Layout.fillWidth: true
                implicitHeight: 44
                text: I18n.t("add", "Add")
                enabled: ruleValue.text.trim().length > 0
                onClicked: {
                    if (SplitProxy.addRule(root.matchers[matcher.currentIndex][0],
                                           ruleValue.text, ruleRoute.currentIndex === 1 ? "direct" : "warp")) {
                        ruleValue.clear()
                        Qt.callLater(() => ruleList.positionViewAtEnd())
                    }
                }
            }
        }
        Rectangle {
            id: rulesEmpty
            objectName: "splitRulesEmpty"
            visible: SplitProxy.installed && SplitProxy.rules.length === 0
            Layout.fillWidth: true
            implicitHeight: emptyBody.implicitHeight + 24
            radius: 10
            color: Theme.surfaceRaised
            border.color: Theme.border

            RowLayout {
                id: emptyBody
                anchors.fill: parent
                anchors.margins: 12
                spacing: 10
                RuleIcon {}
                Text {
                    Layout.fillWidth: true
                    text: I18n.warp("No routing rules yet")
                    color: Theme.textMuted
                    font.pixelSize: 14
                    wrapMode: Text.Wrap
                }
            }
        }
        Rectangle {
            visible: SplitProxy.rules.length > 0
            Layout.fillWidth: true
            implicitHeight: table.implicitHeight + 2
            radius: 10
            color: Theme.surfaceRaised
            border.color: Theme.border

            ColumnLayout {
                id: table
                anchors.fill: parent
                anchors.margins: 1
                spacing: 0
                RowLayout {
                    Layout.fillWidth: true
                    Layout.leftMargin: 10
                    Layout.rightMargin: 10
                    Layout.preferredHeight: 30
                    spacing: 8
                    Text {
                        Layout.fillWidth: true
                        text: I18n.warp("Match")
                        horizontalAlignment: Text.AlignLeft
                        color: Theme.textMuted
                        font.pixelSize: 14
                    }
                    Text {
                        Layout.preferredWidth: ruleList.routeWidth
                        text: I18n.warp("Route")
                        horizontalAlignment: Text.AlignLeft
                        color: Theme.textMuted
                        font.pixelSize: 14
                    }
                    Item { Layout.preferredWidth: 102 }
                }
                ListView {
                    id: ruleList
                    objectName: "splitRulesTable"
                    readonly property int routeWidth: Math.max(78, directMetrics.advanceWidth + 16)
                    Layout.fillWidth: true
                    Layout.preferredHeight: Math.min(count, 5) * 52
                    clip: true
                    boundsBehavior: Flickable.StopAtBounds
                    ScrollBar.vertical: StyledScrollBar {}
                    model: SplitProxy.rules
                    TextMetrics { id: directMetrics; text: I18n.warp("Direct"); font.pixelSize: 14 }
                    delegate: Rectangle {
                        id: ruleRow
                        required property int index
                        required property var modelData
                        width: ListView.view.width
                        height: 52
                        color: rowHover.hovered ? Theme.surfaceHover : Theme.surfaceRaised
                        HoverHandler { id: rowHover }
                        Rectangle { width: parent.width; height: 1; color: Theme.border }
                        RowLayout {
                            anchors.fill: parent
                            anchors.leftMargin: 10
                            anchors.rightMargin: 16
                            spacing: 8
                            RuleIcon { kind: ruleRow.modelData.kind; value: ruleRow.modelData.value }
                            ColumnLayout {
                                Layout.fillWidth: true
                                Layout.minimumWidth: 0
                                spacing: 0
                                Text {
                                    Layout.fillWidth: true
                                    text: I18n.technical(ruleRow.modelData.kind === "process_path"
                                        ? root.appName(ruleRow.modelData.value) : ruleRow.modelData.value)
                                    textFormat: Text.PlainText
                                    color: Theme.text
                                    font.pixelSize: 14
                                    font.weight: Font.DemiBold
                                    horizontalAlignment: Text.AlignLeft
                                    elide: Text.ElideRight
                                }
                                Text {
                                    Layout.fillWidth: true
                                    text: Number(ruleRow.index + 1).toLocaleString(Qt.locale(I18n.language), "f", 0)
                                        + " · " + root.kindLabel(ruleRow.modelData.kind)
                                    horizontalAlignment: Text.AlignLeft
                                    color: Theme.textMuted
                                    font.pixelSize: 14
                                    elide: Text.ElideRight
                                }
                                HoverHandler { id: matchHover }
                                SplitToolTip {
                                    visible: matchHover.hovered && !actions.visible
                                    text: I18n.technical(ruleRow.modelData.value)
                                }
                            }
                            Item {
                                Layout.preferredWidth: ruleList.routeWidth
                                Layout.preferredHeight: 26
                                Rectangle {
                                    width: routeLabel.implicitWidth + 14
                                    height: parent.height
                                    anchors.left: parent.left
                                    radius: 7
                                    color: ruleRow.modelData.target === "direct" ? Theme.surfaceBright : Theme.accentSoft
                                    Text {
                                        id: routeLabel
                                        anchors.centerIn: parent
                                        text: ruleRow.modelData.target === "direct" ? I18n.warp("Direct") : "WARP"
                                        color: Theme.text
                                        font.pixelSize: 14
                                    }
                                }
                            }
                            AppButton {
                                id: ruleActionsButton
                                objectName: "splitRuleActionsButton"
                                implicitWidth: 44
                                implicitHeight: 44
                                text: "⋯"
                                font.pixelSize: 18
                                quiet: !actions.visible
                                Accessible.name: I18n.warp("Rule actions")
                                Accessible.description: ruleRow.modelData.value
                                onClicked: actions.openAtButton()
                                Popup {
                                    id: actions
                                    objectName: "splitRuleActions"
                                    parent: Overlay.overlay
                                    width: Math.min(parent ? parent.width - 16 : 240,
                                                    actionItems.implicitWidth + leftPadding + rightPadding)
                                    padding: 3
                                    focus: true
                                    closePolicy: Popup.CloseOnEscape | Popup.CloseOnPressOutside
                                    onOpened: detailsAction.forceActiveFocus()
                                    onClosed: if (ruleActionsButton.visible) ruleActionsButton.forceActiveFocus()
                                    function openAtButton() {
                                        if (!parent)
                                            return
                                        const edge = 8
                                        const gap = 6
                                        const anchor = ruleActionsButton.mapToItem(parent, 0, 0)
                                        const alignedX = I18n.rtl ? anchor.x : anchor.x + ruleActionsButton.width - width
                                        const below = anchor.y + ruleActionsButton.height + gap
                                        const above = anchor.y - gap
                                        const spaceBelow = parent.height - edge - below
                                        const spaceAbove = above - edge
                                        const desiredHeight = actionItems.implicitHeight + topPadding + bottomPadding
                                        const openBelow = desiredHeight <= spaceBelow || spaceBelow >= spaceAbove
                                        height = Math.min(desiredHeight, Math.max(0, openBelow ? spaceBelow : spaceAbove))
                                        if (height <= topPadding + bottomPadding)
                                            return
                                        x = Math.max(edge, Math.min(alignedX, parent.width - width - edge))
                                        y = openBelow ? below : above - height
                                        open()
                                    }
                                    background: Rectangle {
                                        color: Theme.surface
                                        border.color: Theme.borderBright
                                        radius: Theme.radiusSmall
                                    }
                                    contentItem: Flickable {
                                        clip: true
                                        contentHeight: actionItems.implicitHeight
                                        boundsBehavior: Flickable.StopAtBounds
                                        ColumnLayout {
                                            id: actionItems
                                            width: parent.width
                                            spacing: 0
                                            RuleMenuItem {
                                                id: detailsAction
                                                Layout.fillWidth: true
                                                objectName: "splitRuleDetailsItem"
                                                text: I18n.warp("Rule details")
                                                onClicked: {
                                                    actions.close()
                                                    ruleDetails.rule = ruleRow.modelData
                                                    ruleDetails.trigger = ruleActionsButton
                                                    ruleDetails.open()
                                                }
                                            }
                                            RuleMenuItem {
                                                Layout.fillWidth: true
                                                symbol: "arrow-up"
                                                text: I18n.warp("Move up")
                                                visible: ruleRow.index > 0
                                                enabled: root.mutable
                                                onClicked: {
                                                    actions.close()
                                                    SplitProxy.moveRule(ruleRow.index, -1)
                                                }
                                            }
                                            RuleMenuItem {
                                                Layout.fillWidth: true
                                                symbol: "arrow-down"
                                                text: I18n.warp("Move down")
                                                visible: ruleRow.index < ruleList.count - 1
                                                enabled: root.mutable
                                                onClicked: {
                                                    actions.close()
                                                    SplitProxy.moveRule(ruleRow.index, 1)
                                                }
                                            }
                                        }
                                    }
                                }
                            }
                            AppButton {
                                id: removeRuleButton
                                objectName: "splitRemoveRuleButton"
                                implicitWidth: 44
                                implicitHeight: 44
                                text: "×"
                                enabled: root.mutable
                                Accessible.name: I18n.warp("Remove rule")
                                Accessible.description: ruleRow.modelData.value
                                SplitToolTip {
                                    visible: removeRuleButton.hovered
                                    text: I18n.warp("Remove rule")
                                }
                                onClicked: SplitProxy.deleteRule(ruleRow.index)
                            }
                        }
                    }
                }
            }
        }

        AppButton {
            visible: SplitProxy.enabled && SplitProxy.installed
            implicitHeight: 44
            text: root.optionsExpanded ? I18n.warp("Hide proxy settings") : I18n.warp("Proxy settings & LAN sharing")
            onClicked: root.optionsExpanded = !root.optionsExpanded
        }
        GridLayout {
            visible: SplitProxy.enabled && SplitProxy.installed && root.optionsExpanded
            Layout.fillWidth: true
            columns: width >= 430 ? 2 : 1
            columnSpacing: 12
            rowSpacing: 8
            enabled: root.mutable

            ColumnLayout {
                Layout.fillWidth: true
                Text { text: I18n.warp("Local listener port"); color: Theme.textMuted; font.pixelSize: 14 }
                StyledTextField {
                    id: localPort
                    Layout.fillWidth: true
                    implicitHeight: 44
                    text: SplitProxy.localPort
                    inputMethodHints: Qt.ImhDigitsOnly
                    Accessible.name: I18n.warp("Local listener port")
                }
            }
            ColumnLayout {
                Layout.fillWidth: true
                Text { text: I18n.warp("Unmatched traffic"); color: Theme.textMuted; font.pixelSize: 14 }
                StyledComboBox {
                    id: defaultRoute
                    Layout.fillWidth: true
                    implicitHeight: 44
                    model: [I18n.warp("Through WARP"), I18n.warp("Direct (bypass WARP)")]
                    currentIndex: SplitProxy.fallback === "direct" ? 1 : 0
                    Accessible.name: I18n.warp("Default route for unmatched traffic")
                }
            }
        }
        CheckBox {
            id: lanSharing
            visible: SplitProxy.enabled && SplitProxy.installed && root.optionsExpanded
            enabled: root.mutable && root.warpReady
            checked: SplitProxy.lanConfigured
            implicitHeight: 44
            text: I18n.warp("Share proxy on my LAN")
            palette.windowText: Theme.text
            font.pixelSize: 14
        }
        ColumnLayout {
            visible: SplitProxy.enabled && SplitProxy.installed && root.optionsExpanded && lanSharing.checked
            Layout.fillWidth: true
            Text {
                Layout.fillWidth: true
                text: I18n.warp("Use a trusted private network only. LAN proxy credentials are not encrypted in transit. Do not forward this port to the internet.")
                color: Theme.warning
                font.pixelSize: 14
                wrapMode: Text.Wrap
            }
            GridLayout {
                Layout.fillWidth: true
                columns: width >= 430 ? 2 : 1
                enabled: root.mutable
                StyledTextField {
                    id: lanAddress
                    Layout.fillWidth: true
                    implicitHeight: 44
                    placeholderText: I18n.warp("This computer’s LAN IPv4 address")
                    Accessible.name: placeholderText
                }
                StyledTextField {
                    id: lanPort
                    Layout.fillWidth: true
                    implicitHeight: 44
                    text: "10809"
                    Accessible.name: I18n.warp("LAN listener port")
                    inputMethodHints: Qt.ImhDigitsOnly
                }
            }
            Text {
                visible: root.running && SplitProxy.lanEndpoint.length > 0
                Layout.fillWidth: true
                text: I18n.warp("LAN endpoint: %1 · Username: pywarp").arg(I18n.technical(SplitProxy.lanEndpoint))
                textFormat: Text.PlainText
                color: Theme.text
                font.pixelSize: 14
                wrapMode: Text.Wrap
            }
            StyledTextField {
                visible: root.running && SplitProxy.lanPassword.length > 0
                Layout.fillWidth: true
                implicitHeight: 44
                readOnly: true
                selectByMouse: true
                text: SplitProxy.lanPassword
                Accessible.name: I18n.warp("Generated LAN proxy password")
            }
        }

        AppButton {
            visible: SplitProxy.enabled && SplitProxy.installed && root.optionsExpanded
            implicitHeight: 44
            enabled: root.mutable
            text: I18n.warp("Save proxy settings")
            onClicked: SplitProxy.saveOptions(localPort.text, defaultRoute.currentIndex === 1 ? "direct" : "warp",
                                              lanSharing.checked, lanAddress.text, lanPort.text)
        }
        AppButton {
            visible: SplitProxy.canRetry
                || (SplitProxy.enabled && !SplitProxy.installed && SplitProxy.phase === "idle")
            implicitHeight: 44
            text: SplitProxy.installed ? I18n.warp("Try again") : I18n.warp("Download sing-box")
            onClicked: SplitProxy.retry()
        }
        Text {
            Layout.fillWidth: true
            visible: SplitProxy.message.length > 0
            text: I18n.warp(SplitProxy.message)
            textFormat: Text.PlainText
            color: Theme.textMuted
            font.pixelSize: 14
            wrapMode: Text.WrapAtWordBoundaryOrAnywhere
        }
    }
}
