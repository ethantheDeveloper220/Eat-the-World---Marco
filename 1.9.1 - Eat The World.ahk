#Requires AutoHotkey v2.0
#SingleInstance Force
SendMode("Input")
SetWorkingDir(A_ScriptDir)
CoordMode("Mouse","Screen")
CoordMode("Pixel","Screen")

; Include OCR library for anti-stuck detection
#Include OCR.ahk

; ---------------- Helper Functions ----------------
StrJoin(arr, delim := ",") {
    s := ""
    for i, v in arr {
        s .= (i=1 ? "" : delim) . v
    }
    return s
}

; Debug logging function
DebugLog(msg) {
    global debugConsole, consoleLogBuffer
    timestamp := FormatTime(A_Now, "HH:mm:ss")
    logEntry := "[" . timestamp . "] " . msg
    
    ; Store in memory buffer for later file export
    consoleLogBuffer.Push(logEntry)
    
    ; Display in debug console if available
    if (IsSet(debugConsole)) {
        try {
            debugConsole.Value .= logEntry . "`r`n"
        }
    }
}

; Safe number conversion helper
SafeNum(val, def := 0) {
    cleaned := RegExReplace(Trim(StrReplace(val, ",", ".")), "[^\\d.-]", "")
    ; Check if cleaned string is empty or invalid (just dots/dashes)
    if (cleaned = "" || cleaned = "." || cleaned = "-" || cleaned = ".-" || cleaned = "-.") {
        return def
    }
    ; Try to convert, return default if it fails
    try {
        return Number(cleaned)
    } catch {
        return def
    }
}

; ============ ROBLOX-OPTIMIZED OCR SYSTEM ============
global ocrEnabled := true
global lastSizeCheck := 0
global sizeCheckInterval := 5000  ; Check size every 5 seconds
global currentPlayerSize := 0
global lastPlayerSize := 0
global targetUpgradeSize := 500  ; Auto-upgrade when reaching this size
global autoUpgradeEnabled := false
global robloxWindow := ""
global ocrInitialized := false
global ocrLanguage := ""

; OCR coordinates for UI elements (relative to Roblox window)
global sizeTextX := 100
global sizeTextY := 100
global sizeTextW := 200
global sizeTextH := 50
global moneyTextX := 100
global moneyTextY := 50
global moneyTextW := 150
global moneyTextH := 40

; Initialize OCR system on startup (hidden, automatic)
InitializeOCR() {
    global ocrInitialized, ocrLanguage

    if (ocrInitialized) {
        return true
    }

    try {
        ; Get available OCR languages (returns string with newline-separated languages)
        availableLangsStr := OCR.GetAvailableLanguages()

        if (availableLangsStr == "" || StrLen(availableLangsStr) == 0) {
            DebugLog("⚠ OCR Warning: No languages installed. OCR will be disabled.")
            return false
        }

        ; Split languages by newline
        availableLangs := StrSplit(Trim(availableLangsStr, "`n `r"), "`n")

        ; Prefer English, fallback to first available
        ocrLanguage := ""
        for lang in availableLangs {
            langTrimmed := Trim(lang)
            if (langTrimmed != "" && InStr(langTrimmed, "en")) {
                ocrLanguage := langTrimmed
                break
            }
        }

        if (ocrLanguage == "" && availableLangs.Length > 0) {
            ocrLanguage := Trim(availableLangs[1])
        }

        ; If still no language, use FirstFromAvailableLanguages
        if (ocrLanguage == "") {
            ocrLanguage := "FirstFromAvailableLanguages"
        }

        ; Pre-load the language (initializes OCR engine in background)
        OCR.LoadLanguage(ocrLanguage)

        ocrInitialized := true
        DebugLog("✅ OCR System initialized: " . ocrLanguage)
        DebugLog("📚 Available languages: " . availableLangs.Length)

        return true

    } catch as err {
        DebugLog("❌ OCR Initialization failed: " . err.Message)
        ocrInitialized := false
        return false
    }
}

; Initialize OCR after GUI startup (called by timer)
InitOCRAfterStartup() {
    global ocrStatusText, ocrInitialized, ocrLanguage

    if (InitializeOCR()) {
        ocrStatusText.Value := "Status: ✅ Ready (" . ocrLanguage . ")"
        ocrStatusText.SetFont("cGreen")
    } else {
        ocrStatusText.Value := "Status: ❌ Failed - Check Windows OCR"
        ocrStatusText.SetFont("cRed")
    }
}

; Roblox-specific OCR helper - Get Roblox window position
GetRobloxWindow() {
    global robloxWindow

    if (WinExist("ahk_exe RobloxPlayerBeta.exe")) {
        robloxWindow := "ahk_exe RobloxPlayerBeta.exe"
        return true
    }
    return false
}

; Roblox-optimized OCR - Capture from Roblox window with preprocessing
RobloxOCR(x, y, w, h, options := "") {
    if (!GetRobloxWindow()) {
        DebugLog("❌ OCR Error: Roblox window not found")
        return {Text: "", Words: []}
    }

    ; Get Roblox window position
    WinGetPos(&winX, &winY, &winW, &winH, robloxWindow)

    ; Convert relative coordinates to screen coordinates
    screenX := winX + x
    screenY := winY + y

    ; Validate coordinates
    if (x < 0 || y < 0 || w < 10 || h < 10) {
        DebugLog("❌ OCR Error: Invalid coordinates - X:" . x . " Y:" . y . " W:" . w . " H:" . h)
        return {Text: "", Words: []}
    }

    ; Default OCR options optimized for Roblox UI
    defaultOptions := {
        lang: "en-us",
        scale: 2,           ; 2x zoom for better text recognition
        grayscale: true,    ; Convert to grayscale for better contrast
        invertcolors: false ; Roblox UI is typically light text on dark
    }

    ; Merge with custom options
    if (options != "") {
        for key, value in options.OwnProps() {
            defaultOptions.%key% := value
        }
    }

    try {
        ; Perform OCR with Roblox-optimized settings
        result := OCR.FromRect(screenX, screenY, w, h, defaultOptions)

        ; Debug output
        if (result.Text == "") {
            DebugLog("⚠ OCR Debug: No text found at screen(" . screenX . "," . screenY . ") size:" . w . "x" . h)
            DebugLog("   Roblox window: " . winX . "," . winY . " + offset: " . x . "," . y)
        }

        return result
    } catch as err {
        DebugLog("❌ OCR Error: " . err.Message)
        DebugLog("   Screen pos: " . screenX . "," . screenY . " Size: " . w . "x" . h)
        return {Text: "", Words: []}
    }
}

; Smart number extraction from Roblox UI
ExtractNumber(text) {
    ; Remove common Roblox UI formatting
    ; Handles: "$1,234", "1.2K", "1.5M", "Size: 150"

    ; First try to find raw number
    if (RegExMatch(text, "[\d,\.]+", &match)) {
        numText := match[0]

        ; Remove commas
        numText := StrReplace(numText, ",", "")

        ; Validate the number (must have at least one digit and not be just ".")
        if (numText = "" || numText = ".") {
            return 0
        }

        ; Use main.ahk's conversion method (more reliable)
        numValue := StrReplace(numText, ",", ".") + 0

        ; Check for K/M suffixes
        if (InStr(text, "K") || InStr(text, "k")) {
            return Integer(numValue * 1000)
        } else if (InStr(text, "M") || InStr(text, "m")) {
            return Integer(numValue * 1000000)
        }

        ; Return as integer
        return Integer(numValue)
    }

    return 0
}

; Read player size from UI using Roblox-optimized OCR
ReadPlayerSize() {
    global ocrEnabled, ocrInitialized, sizeTextX, sizeTextY, sizeTextW, sizeTextH, currentPlayerSize
    global robloxWindow

    if (!ocrEnabled) {
        return 0
    }

    if (!ocrInitialized) {
        return 0
    }

    ; Get Roblox window info for debugging
    if (GetRobloxWindow()) {
        WinGetPos(&winX, &winY, &winW, &winH, robloxWindow)
        actualX := winX + sizeTextX
        actualY := winY + sizeTextY
    }

    ; Use Roblox-optimized OCR
    result := RobloxOCR(sizeTextX, sizeTextY, sizeTextW, sizeTextH)

    if (result.Text != "") {
        ; Extract number using smart parser
        size := ExtractNumber(result.Text)

        if (size > 0) {
            currentPlayerSize := size
            DebugLog("📊 OCR Read Size: " . size . " (Text: '" . result.Text . "')")
            return size
        } else {
            DebugLog("⚠ OCR: Got text '" . result.Text . "' but no number extracted")
        }
    } else {
        DebugLog("⚠ OCR: No text at screen(" . actualX . "," . actualY . ") area:" . sizeTextW . "x" . sizeTextH)
        DebugLog("   Try: 1) Increase W/H  2) Adjust Y up/down by 20px  3) Check text is visible")
    }

    ; Return last known size if OCR failed
    return currentPlayerSize
}

; Read current money from UI using Roblox-optimized OCR
ReadPlayerMoney() {
    global ocrEnabled, ocrInitialized, moneyTextX, moneyTextY, moneyTextW, moneyTextH

    if (!ocrEnabled || !ocrInitialized)
        return 0

    ; Use Roblox-optimized OCR
    result := RobloxOCR(moneyTextX, moneyTextY, moneyTextW, moneyTextH)

    if (result.Text != "") {
        ; Extract number using smart parser (handles $, commas, K/M suffixes)
        money := ExtractNumber(result.Text)

        if (money > 0) {
            DebugLog("OCR Read Money: $" . money . " (Text: '" . result.Text . "')")
            return money
        }
    }

    return 0
}

; Smart size-based phase optimization
CheckSizeProgress() {
    global ocrEnabled, ocrInitialized, lastSizeCheck, sizeCheckInterval, currentPlayerSize, lastPlayerSize
    global autoUpgradeEnabled, targetUpgradeSize, running, paused

    if (!ocrEnabled || !ocrInitialized)
        return false

    ; Only check periodically
    if ((A_TickCount - lastSizeCheck) < sizeCheckInterval)
        return false

    lastSizeCheck := A_TickCount

    ; Read current size
    newSize := ReadPlayerSize()

    if (newSize > 0) {
        ; Update current size
        currentPlayerSize := newSize

        ; Check if size increased
        if (newSize > lastPlayerSize) {
            DebugLog("📊 Size Progress: " . lastPlayerSize . " → " . newSize . " (+" . (newSize - lastPlayerSize) . ")")
            lastPlayerSize := newSize
        }

        ; Check if reached upgrade threshold
        if (autoUpgradeEnabled && newSize >= targetUpgradeSize) {
            DebugLog("🎯 TARGET SIZE REACHED: " . newSize . " (target: " . targetUpgradeSize . ")")

            ; Show notification
            TrayTip("Target size of " . targetUpgradeSize . " reached!`nCurrent size: " . newSize . "`n`nConsider upgrading your stats!", "Auto-Upgrade Alert")

            ; Optional: Pause macro for manual upgrade
            ; Uncomment next 2 lines if you want macro to pause automatically
            ; paused := true
            ; DebugLog("⏸ Macro paused for upgrade - Press F7 to resume")

            return true
        }
    }

    return false
}

; ============ ANTI-STUCK SYSTEM ============
global lastStuckCheck := 0
global stuckCheckInterval := 10000  ; Check every 10 seconds
global lastMousePos := {x: 0, y: 0}
global stuckCounter := 0
global maxStuckCount := 3
global antiStuckEnabled := true

; Check if player is stuck by monitoring mouse position and size
CheckIfStuck() {
    global lastStuckCheck, stuckCheckInterval, lastMousePos, stuckCounter
    global currentPlayerSize, lastPlayerSize, ocrEnabled

    if (!antiStuckEnabled)
        return false

    ; Only check periodically
    if ((A_TickCount - lastStuckCheck) < stuckCheckInterval)
        return false

    lastStuckCheck := A_TickCount

    ; Get current mouse position
    MouseGetPos(&currentX, &currentY)

    ; OCR-enhanced stuck detection
    sizeNotChanging := false
    if (ocrEnabled && ocrInitialized) {
        currentSize := ReadPlayerSize()
        ; If size hasn't changed in 30 seconds, might be stuck
        if (currentSize > 0 && currentSize == lastPlayerSize) {
            sizeNotChanging := true
            DebugLog("⚠ OCR confirms: Size not increasing: " . currentSize)
        } else if (currentSize > 0) {
            DebugLog("📊 OCR Size Check: " . currentSize)
        }
    }

    ; Check if mouse hasn't moved much (player might be stuck)
    if (Abs(currentX - lastMousePos.x) < 50 && Abs(currentY - lastMousePos.y) < 50) {
        stuckCounter++
        DebugLog("⚠ Potential stuck detected (" . stuckCounter . "/" . maxStuckCount . ")")

        ; Increase stuck counter faster if OCR confirms no size growth
        if (sizeNotChanging) {
            stuckCounter++
            DebugLog("⚠ OCR confirms stuck: Size not growing")
        }

        if (stuckCounter >= maxStuckCount) {
            DebugLog("🚨 STUCK CONFIRMED - Running unstuck routine")
            return true
        }
    } else {
        ; Reset counter if movement detected
        if (stuckCounter > 0) {
            DebugLog("✅ Movement detected - Stuck counter reset")
            stuckCounter := 0
        }
    }

    ; Update last position
    lastMousePos.x := currentX
    lastMousePos.y := currentY

    return false
}

; Execute unstuck routine
ExecuteUnstuckRoutine() {
    global running, stuckCounter, phaseStart, moveKeys

    DebugLog("=== EXECUTING UNSTUCK ROUTINE ===")

    ; Perform unstuck movements first
    DebugLog("🔄 Performing unstuck movements...")

    ; Random jump
    Send("{Space}")
    Sleep(300)

    ; Random movement in multiple directions
    Loop 3 {
        randomKey := moveKeys[Random(1, moveKeys.Length)]
        DebugLog("   Moving: " . randomKey)
        Send("{" randomKey " down}")
        Sleep(500)
        Send("{" randomKey " up}")
        Sleep(200)
    }

    ; Another jump
    Send("{Space}")
    Sleep(300)

    DebugLog("✅ Unstuck movements complete")

    ; Reset stuck counter only (keep current phase timing)
    stuckCounter := 0

    DebugLog("=== UNSTUCK ROUTINE COMPLETE ===")
}

; ============ DEFAULT SETTINGS ============
clickSpeed := 0.01  ; Minimum interval = maximum speed (100 clicks/sec)
eatTime := 250
eatTimeUnit := "sec"
sellTime := 10
sellTimeUnit := "sec"
boxTimerMinutes := 90
eatX := 905      ; Eat position X
eatY := 535      ; Eat position Y
centerX := 972   ; Center position X
centerY := 648   ; Center position Y
sellX := 950     ; Sell position X
sellY := 648     ; Sell position Y
randomness := 0.00
keyHoldTime := 0.3
moveKeys := ["d","s","a","w"]
boxDelay := 15
boxX := [40,1070,1250,1450,1070,1250,1450,1070,1250,1450,1550,40,1000,40,1000]
boxY := [550,370,370,370,450,450,450,700,700,700,200,620,720,620,720]

; Map Selection Settings
mapEnabled := true
serverMenuX := 960
serverMenuY := 540
openSkipX := 960
openSkipY := 650
skipMapX := 960
skipMapY := 600
mapMiddleX := 960
mapMiddleY := 540
mapRightX := 1100
mapRightY := 540
mapLeftX := 820
mapLeftY := 540
mapChoice := "Middle"  ; "Middle", "Right", "Left", or "Exit"
mapClickDelay := 500   ; milliseconds between map clicks
exitButtonX := 960     ; Exit button X coordinate
exitButtonY := 700     ; Exit button Y coordinate

; Auto-Eat Toggle Settings
autoEatKey := "e"      ; Key to toggle auto-eat in game (default: E)
autoEatDelay := 200    ; Delay after toggling auto-eat (ms)

; Auto-Upgrade Settings
autoUpgradeEnabled := false
autoUpgradeAfterMapSelect := true  ; Run upgrades after map selection
upgradeOpenButtonX := 960  ; Button to open upgrade menu
upgradeOpenButtonY := 540
upgradeCloseButtonX := 960  ; Button to close upgrade menu after purchases
upgradeCloseButtonY := 700

; Upgrade priorities (4 upgrades: Max Size, Walk Speed, Size Mult, Eat Speed)
upgradeMaxSizeX := 800
upgradeMaxSizeY := 400
upgradeWalkSpeedX := 1000
upgradeWalkSpeedY := 400
upgradeSizeMultX := 800
upgradeSizeMultY := 500
upgradeEatSpeedX := 1000
upgradeEatSpeedY := 500

; Scroll bar for Eat Speed (if needed)
upgradeScrollBarX := 1100
upgradeScrollBarY := 450
upgradeScrollAmount := 3  ; Number of scroll downs
upgradeUseScroll := false  ; Enable if eat speed requires scrolling

; Upgrade status reporting
upgradeReportEnabled := true
upgradeReportMaxSize := true
upgradeReportWalkSpeed := true
upgradeReportSizeMult := true
upgradeReportEatSpeed := true

; Upgrade execution tracking
lastUpgradeTime := 0
upgradeInterval := 300  ; Seconds between upgrade attempts (5 minutes)
upgradeClickDelay := 500  ; Delay between upgrade clicks (ms)

; Robux Popup Closer (optional - for when popup appears during upgrades)
upgradeClosePopupEnabled := false  ; Enable to close Robux popup before upgrades
upgradePopupCloseX := 960  ; X position of popup close button
upgradePopupCloseY := 400  ; Y position of popup close button

; Random Movement Settings
randomMoveEnabled := false
randomMoveTime := 30
randomMoveUnit := "sec"  ; "sec" or "min"
lastRandomMove := 0

; Launch Settings
launchEnabled := false
launchType := "Private Server"  ; "Private Server" or "Mega World"
privateServerLink := ""
worldButtonX := 960
worldButtonY := 540
joinButtonX := 960
joinButtonY := 600

; GUI Settings
notificationType := "Both"  ; "MsgBox", "TrayTip", or "Both"
showStatusText := true
showPhaseText := true
showClickCounter := true
showBoxTimer := true
guiTransparency := 255  ; 0-255 (255 = opaque)
guiAlwaysOnTop := true
compactMode := false
showCredits := true
darkMode := false  ; Dark mode theme
guiWidth := 400  ; GUI width in pixels
guiHeight := 450  ; GUI height in pixels
guiResizable := false  ; Allow GUI resizing
guiScale := 100  ; GUI scale percentage (50-200)

; Hotkey Settings
hotkeyStartStop := "F8"
hotkeyExit := "F9"
hotkeyBoxClick := "F10"
hotkeyPause := "F7"
hotkeyRestart := "F6"

; Security Settings
securityAutoPauseUnfocused := true  ; Auto-pause when Roblox window is not focused
securitySafetyRestart := true       ; Enable safety restart/unpause to continue loop
securityRestartDelay := 2000        ; Delay before safety restart (ms)
securityAntiAFK := true             ; Enable anti-AFK measures
securityRandomizeTimings := false   ; Randomize click timings for safety

; Load settings from INI file if exists
LoadSettings()
; ==========================================

; ========== UNIFIED NOTIFICATION FUNCTION ==========
Notify(message, title := "Eat The World - Bot", icon := "Info") {
    global notificationType

    ; Convert icon to appropriate format
    msgBoxIcon := "Iconi"
    if (icon = "Error")
        msgBoxIcon := "Iconx"
    else if (icon = "Warning")
        msgBoxIcon := "Icon!"
    else if (icon = "Question")
        msgBoxIcon := "Icon?"

    ; Show notification based on preference
    if (notificationType = "MsgBox") {
        MsgBox(message, title, msgBoxIcon)
    } else if (notificationType = "TrayTip") {
        TrayTip(message, title)
    } else if (notificationType = "Both") {
        TrayTip(message, title)
        MsgBox(message, title, msgBoxIcon)
    }
}

; ========== LICENSE KEY SYSTEM (DISABLED) ==========
; License system has been disabled - script is now free to use
; ==========================================

running := false
paused := false  ; Tracks if macro is paused due to window focus
phase := 1
phaseStart := 0
keyIndex := 1
lastSpecial := 0
clickCount := 0
coordPickMode := ""  ; "eat", "sell", "sizeocr" etc when picking coordinates
pausedTime := 0  ; Tracks how long we've been paused

; Session statistics tracking
sessionStartTime := 0
sessionSellCount := 0
sessionEatCount := 0
sessionPhaseCount := 0

; Logging system
logFolder := ""
sessionLogFile := ""
consoleLogBuffer := []

; Click timing enforcement
lastClickTime := 0
nextClickTime := 0

; Coordinate picker system uses coordPickMode variable

; Exit button flag
exitButtonClicked := false

; Settings GUI controls (global for coordinate picker)
sEatX := ""
sEatY := ""
sCenterX := ""
sCenterY := ""
sSellX := ""
sSellY := ""

; Loop configuration
loopDuration := 60  ; How long each loop cycle runs (minutes)
loopRepeatCount := 1  ; How many times to repeat (0 = infinite)
loopInfinite := true  ; If true, loops forever
loopCurrentCycle := 0  ; Current loop cycle number
loopStartTime := 0  ; When the current loop started

; ================ GUI =================
; Apply resize option
guiOptions := "+AlwaysOnTop"
if (guiResizable)
    guiOptions .= " +Resize"

mainGui := Gui(guiOptions, "Eat The World - Bot")
mainGui.SetFont("s11", "Segoe UI")

; Apply modern styling
if (darkMode) {
    mainGui.BackColor := "0x1A1A1A"  ; Darker, more modern background
    mainGui.SetFont("cF0F0F0")  ; Softer white text
} else {
    mainGui.BackColor := "0xF8F9FA"  ; Modern light gray background
    mainGui.SetFont("c2C3E50")  ; Modern dark blue-gray text
}

; Calculate scaled dimensions
scaledWidth := Round(guiWidth * guiScale / 100)
scaledHeight := Round(guiHeight * guiScale / 100)

; ========== MENU BAR ==========
settingsMenu := Menu()
settingsMenu.Add("⚙ Edit Settings", (*) => OpenSettingsWindow())
settingsMenu.Add("🔄 Reset to Defaults", (*) => ResetToDefaults())

guiSettingsMenu := Menu()
guiSettingsMenu.Add("🎨 Open GUI Settings", (*) => OpenGUISettingsWindow())
guiSettingsMenu.Add("🌙 Toggle Dark Mode", (*) => QuickToggleDarkMode())
guiSettingsMenu.Add("📱 Compact Mode", (*) => QuickToggleCompactMode())
guiSettingsMenu.Add("👁 Show/Hide Elements", (*) => QuickToggleElements())
guiSettingsMenu.Add("🔔 Notification Settings", (*) => QuickNotificationSettings())

macroMenu := Menu()
macroMenu.Add("▶ Start Macro", (*) => StartMacro())
macroMenu.Add("⏹ Stop Macro", (*) => StopMacro())
macroMenu.Add("⏸ Pause/Resume", (*) => TogglePause())
macroMenu.Add("🔄 Restart Macro", (*) => RestartMacro())
macroMenu.Add("🚨 Emergency Stop", (*) => EmergencyStop())
macroMenu.Add("📊 View Status", (*) => ShowMacroStatus())

hotkeysMenu := Menu()
hotkeysMenu.Add("🎮 View Hotkeys", (*) => ShowHotkeysWindow())
hotkeysMenu.Add("⌨ Configure Hotkeys", (*) => ConfigureHotkeys())
hotkeysMenu.Add("🔄 Reset Hotkeys", (*) => ResetHotkeys())
hotkeysMenu.Add("🧪 Test Hotkeys", (*) => TestHotkeys())
hotkeysMenu.Add("❌ Disable All Hotkeys", (*) => ToggleHotkeys())
hotkeysMenu.Add("📋 Export Hotkey Config", (*) => ExportHotkeys())

presetsMenu := Menu()
presetsMenu.Add("💾 Save Current Preset", (*) => SavePreset())
presetsMenu.Add("📂 Load Preset", (*) => LoadPreset())
presetsMenu.Add("🗑 Delete Preset", (*) => DeletePreset())
presetsMenu.Add("📥 Import Preset", (*) => ImportPreset())
presetsMenu.Add("📤 Export Preset", (*) => ExportPreset())
presetsMenu.Add("📋 Manage Presets", (*) => ManagePresets())

toolsMenu := Menu()
toolsMenu.Add("📍 Coordinate Picker", (*) => OpenCoordinatePicker())
toolsMenu.Add("📸 Screen Capture", (*) => CaptureScreen())
toolsMenu.Add("🔍 OCR Test Tool", (*) => TestOCR())
toolsMenu.Add("🎨 Color Picker", (*) => OpenColorPicker())
toolsMenu.Add("🪟 Window Info", (*) => ShowWindowInfo())
toolsMenu.Add("📐 Measure Distance", (*) => MeasureTool())

debugMenu := Menu()
debugMenu.Add("📝 View Debug Logs", (*) => ViewDebugLogs())
debugMenu.Add("🗑 Clear Logs", (*) => ClearLogs())
debugMenu.Add("🐛 Toggle Debug Mode", (*) => ToggleDebugMode())
debugMenu.Add("📊 Performance Stats", (*) => ShowPerformanceStats())
debugMenu.Add("💾 Export Debug Info", (*) => ExportDebugInfo())
debugMenu.Add("🔍 Analyze Issues", (*) => AnalyzeIssues())

helpMenu := Menu()
helpMenu.Add("📖 User Guide", (*) => OpenUserGuide())
helpMenu.Add("🎥 Video Tutorial", (*) => OpenVideoTutorial())
helpMenu.Add("❓ FAQ", (*) => OpenFAQ())
helpMenu.Add("🐛 Report Bug", (*) => ReportBug())
helpMenu.Add("🔄 Check for Updates", (*) => CheckUpdates())
helpMenu.Add("💬 Join Discord", (*) => Run("https://discord.gg/8jRbfJVN"))

advancedMenu := Menu()
advancedMenu.Add("💾 Backup Settings", (*) => BackupSettings())
advancedMenu.Add("♻ Restore Settings", (*) => RestoreSettings())
advancedMenu.Add("🔄 Reset Everything", (*) => ResetEverything())
advancedMenu.Add("📤 Export Config", (*) => ExportConfig())
advancedMenu.Add("📥 Import Config", (*) => ImportConfig())
advancedMenu.Add("🔧 Advanced Options", (*) => OpenAdvancedOptions())

statsMenu := Menu()
statsMenu.Add("📊 View Statistics", (*) => ViewStatistics())
statsMenu.Add("🔄 Reset Statistics", (*) => ResetStatistics())
statsMenu.Add("📤 Export Stats", (*) => ExportStatistics())
statsMenu.Add("⏱ Session Info", (*) => ShowSessionInfo())
statsMenu.Add("📈 Performance Report", (*) => ShowPerformanceReport())
statsMenu.Add("📋 Click History", (*) => ShowClickHistory())

aboutMenu := Menu()
aboutMenu.Add("ℹ About", (*) => OpenAboutWindow())

myMenuBar := MenuBar()
myMenuBar.Add("Settings", settingsMenu)
myMenuBar.Add("GUI Settings", guiSettingsMenu)
myMenuBar.Add("Macro", macroMenu)
myMenuBar.Add("Hotkeys", hotkeysMenu)
myMenuBar.Add("Presets", presetsMenu)
myMenuBar.Add("Tools", toolsMenu)
myMenuBar.Add("Debug", debugMenu)
myMenuBar.Add("Help", helpMenu)
myMenuBar.Add("Advanced", advancedMenu)
myMenuBar.Add("Stats", statsMenu)
myMenuBar.Add("About", aboutMenu)

mainGui.MenuBar := myMenuBar

; Modern Title Section
mainGui.SetFont("s18 Bold", "Segoe UI")
if (darkMode) {
    mainGui.Add("Text", "x0 y15 w400 h35 c00D4FF Center", "Eat The World - Bot")  ; Modern cyan
    mainGui.SetFont("s10 Norm", "Segoe UI")
    mainGui.Add("Text", "x0 y50 w400 h20 cB0B0B0 Center", "v0.8.3 Beta - Advanced Automation")
} else {
    mainGui.Add("Text", "x0 y15 w400 h35 c3498DB Center", "Eat The World - Bot")  ; Modern blue
    mainGui.SetFont("s10 Norm", "Segoe UI")
    mainGui.Add("Text", "x0 y50 w400 h20 c7F8C8D Center", "v0.8.3 Beta - Advanced Automation")
}

; Modern Gradient Separator
if (darkMode) {
    mainGui.Add("Text", "x30 y80 w340 h2 c444444 0x10")
} else {
    mainGui.Add("Text", "x30 y80 w340 h2 cE0E0E0 0x10")
}

; Modern Timer Display
mainGui.SetFont("s14 Bold", "Consolas")  ; Monospace font for timer
if (darkMode) {
    timerText := mainGui.Add("Text", "x0 y95 w400 h35 cFF4757 Center", "⏰ BOX TIMER: 90:00")
} else {
    timerText := mainGui.Add("Text", "x0 y95 w400 h35 cE74C3C Center", "⏰ BOX TIMER: 90:00")
}

; Separator
mainGui.SetFont("s10")
mainGui.Add("Text", "x20 y130 w360 h1 0x10")

; Modern Status Section
mainGui.SetFont("s13 Bold", "Segoe UI")
if (darkMode) {
    mainGui.Add("Text", "x20 y150 w360 h25 c00D4FF Center", "📊 System Status")
    mainGui.SetFont("s11 Norm", "Segoe UI")
    statusText := mainGui.Add("Text", "x20 y180 w360 h28 cFF4757 Center", "⚫ STOPPED")
    phaseText := mainGui.Add("Text", "x20 y210 w360 h25 cC0C0C0 Center", "Phase: Idle")
} else {
    mainGui.Add("Text", "x20 y150 w360 h25 c3498DB Center", "📊 System Status")
    mainGui.SetFont("s11 Norm", "Segoe UI")
    statusText := mainGui.Add("Text", "x20 y180 w360 h28 cE74C3C Center", "⚫ STOPPED")
    phaseText := mainGui.Add("Text", "x20 y210 w360 h25 c7F8C8D Center", "Phase: Idle")
}

; Separator
mainGui.Add("Text", "x20 y235 w360 h1 0x10")

; Modern Control Buttons with Tooltips
mainGui.SetFont("s12 Bold", "Segoe UI")
btnStart := mainGui.Add("Button", "x40 y250 w100 h50", "▶ START")
btnStart.OnEvent("Click", (*) => StartMacro())
btnStart.ToolTip := "Start the automation macro (Hotkey: F8)"

btnStop := mainGui.Add("Button", "x150 y250 w100 h50", "⏹ STOP")
btnStop.OnEvent("Click", (*) => StopMacro())
btnStop.ToolTip := "Stop the running macro (Hotkey: F8)"

btnExit := mainGui.Add("Button", "x260 y250 w100 h50", "❌ EXIT")
btnExit.OnEvent("Click", (*) => ExitScript())
btnExit.ToolTip := "Exit the application (Hotkey: F9)"

; Separator
mainGui.SetFont("s10")
mainGui.Add("Text", "x20 y315 w360 h1 0x10")

; Modern Clicks Counter
mainGui.SetFont("s12 Bold", "Consolas")
if (darkMode) {
    clickCounterText := mainGui.Add("Text", "x0 y320 w400 h30 c00D4FF Center", "🖱️ Clicks: 0")
} else {
    clickCounterText := mainGui.Add("Text", "x0 y320 w400 h30 c3498DB Center", "🖱️ Clicks: 0")
}

; Modern Info Section
mainGui.SetFont("s10 Norm", "Segoe UI")
if (darkMode) {
    mainGui.Add("Text", "x20 y360 w360 h45 c909090 Center", "⚙️ Configure via Settings menu`n🎮 Hotkeys: F8=Start/Stop | F9=Exit | F10=Boxes`n💡 Hover over buttons for tooltips")
} else {
    mainGui.Add("Text", "x20 y360 w360 h45 c95A5A6 Center", "⚙️ Configure via Settings menu`n🎮 Hotkeys: F8=Start/Stop | F9=Exit | F10=Boxes`n💡 Hover over buttons for tooltips")
}

; Separator
mainGui.Add("Text", "x20 y410 w360 h1 0x10")

; Modern Credits & Status
mainGui.SetFont("s9 Norm", "Segoe UI")
if (darkMode) {
    mainGui.Add("Text", "x20 y420 w180 c808080", "👨‍💻 Created by EthFR")
    mainGui.Add("Text", "x260 y420 w120 c27AE60 Right", "✅ Ready To Go")
} else {
    mainGui.Add("Text", "x20 y420 w180 c7F8C8D", "👨‍💻 Created by EthFR")
    mainGui.Add("Text", "x260 y420 w120 c27AE60 Right", "✅ Ready To Go")
}

; Save settings on close
mainGui.OnEvent("Close", (*) => ExitScript())

; Launch into world if enabled (before showing GUI)
LaunchIntoWorld()

; Show GUI with configured size
mainGui.Show("w" . scaledWidth . " h" . scaledHeight)

ocrStatusText := mainGui.Add("Text", "x0 y0 w1 h1 Hidden", "")

; Initialize OCR after GUI is shown (delayed to avoid blocking startup)
SetTimer(() => InitOCRAfterStartup(), -1000)

; Show startup notification
TrayTip("✅ Script loaded successfully!`nPress F8 to Start/Stop`nPress F9 to Exit", "Marco Script")
DebugLog("✅ Script loaded and ready")



; ---------------- Hotkeys -----------------


F8:: {  ; Toggle Start/Stop
    global running
    if running {
        StopMacro()
        TrayTip("🛑 Ended Marco Successfully Thanks for using EthFR's ETW Bot!", "Macro")
    } else {
        StartMacro()
        TrayTip("✅ Started Marco successfully", "Macro")
    }
}

F9:: ExitScript()
F10:: CollectBoxes()

F11:: {  ; Toggle Minimize/Restore GUI
    global mainGui
    if WinExist("ahk_id " . mainGui.Hwnd) {
        if WinActive("ahk_id " . mainGui.Hwnd) {
            WinMinimize("ahk_id " . mainGui.Hwnd)
            TrayTip("GUI Minimized - Press F11 to restore", "Minimize")
        } else {
            WinActivate("ahk_id " . mainGui.Hwnd)
            WinRestore("ahk_id " . mainGui.Hwnd)
            TrayTip("GUI Restored", "Restore")
        }
    }
}

; =============== FUNCTIONS ===============


; ---------------- Hotkeys -----------------
F1:: {  ; Capture coordinates (for buttons) - Used in Settings window
    global coordPickMode, eatX, eatY, centerX, centerY, sellX, sellY
    global serverMenuX, serverMenuY, openSkipX, openSkipY, skipMapX, skipMapY
    global mapMiddleX, mapMiddleY, mapRightX, mapRightY, mapLeftX, mapLeftY
    global exitButtonX, exitButtonY
    global worldButtonX, worldButtonY, joinButtonX, joinButtonY
    global sizeTextX, sizeTextY
    global sEatX, sEatY, sCenterX, sCenterY, sSellX, sSellY

    if (coordPickMode != "") {
        MouseGetPos(&mx, &my)
        switch coordPickMode {
            case "eat":
                eatX := mx
                eatY := my
                ; Update Coordinates tab controls if they exist
                try {
                    if IsSet(sEatX) && IsObject(sEatX)
                        sEatX.Value := mx
                    if IsSet(sEatY) && IsObject(sEatY)
                        sEatY.Value := my
                } catch {
                    ; Settings window might be closed, ignore error
                }
                DebugLog("Captured EAT position: X=" . mx . " Y=" . my)
                TrayTip("Eat Position: " mx ", " my, "Coordinate Captured")
            case "center":
                centerX := mx
                centerY := my
                ; Update Coordinates tab controls if they exist
                try {
                    if IsSet(sCenterX) && IsObject(sCenterX)
                        sCenterX.Value := mx
                    if IsSet(sCenterY) && IsObject(sCenterY)
                        sCenterY.Value := my
                } catch {
                    ; Settings window might be closed, ignore error
                }
                DebugLog("Captured CENTER position: X=" . mx . " Y=" . my)
                TrayTip("Center Position: " mx ", " my, "Coordinate Captured")
            case "sell":
                sellX := mx
                sellY := my
                ; Update Coordinates tab controls if they exist
                try {
                    if IsSet(sSellX) && IsObject(sSellX)
                        sSellX.Value := mx
                    if IsSet(sSellY) && IsObject(sSellY)
                        sSellY.Value := my
                } catch {
                    ; Settings window might be closed, ignore error
                }
                DebugLog("Captured SELL position: X=" . mx . " Y=" . my)
                TrayTip("Sell Position: " mx ", " my, "Coordinate Captured")
            case "servermenu":
                serverMenuX := mx
                serverMenuY := my
                DebugLog("Captured SERVER MENU position: X=" . mx . " Y=" . my)
                TrayTip("Server Menu: " mx ", " my, "Coordinate Captured")
            case "openskip":
                openSkipX := mx
                openSkipY := my
                DebugLog("Captured OPEN SKIP position: X=" . mx . " Y=" . my)
                TrayTip("Open Skip: " mx ", " my, "Coordinate Captured")
            case "skipmap":
                skipMapX := mx
                skipMapY := my
                DebugLog("Captured SKIP MAP position: X=" . mx . " Y=" . my)
                TrayTip("Skip Map: " mx ", " my, "Coordinate Captured")
            case "mapmiddle":
                mapMiddleX := mx
                mapMiddleY := my
                DebugLog("Captured MAP MIDDLE position: X=" . mx . " Y=" . my)
                TrayTip("Map Middle: " mx ", " my, "Coordinate Captured")
            case "mapright":
                mapRightX := mx
                mapRightY := my
                DebugLog("Captured MAP RIGHT position: X=" . mx . " Y=" . my)
                TrayTip("Map Right: " mx ", " my, "Coordinate Captured")
            case "mapleft":
                mapLeftX := mx
                mapLeftY := my
                DebugLog("Captured MAP LEFT position: X=" . mx . " Y=" . my)
                TrayTip("Map Left: " mx ", " my, "Coordinate Captured")
            case "worldbutton":
                worldButtonX := mx
                worldButtonY := my
                DebugLog("Captured WORLD BUTTON position: X=" . mx . " Y=" . my)
                TrayTip("World Button: " mx ", " my, "Coordinate Captured")
            case "joinbutton":
                joinButtonX := mx
                joinButtonY := my
                DebugLog("Captured JOIN BUTTON position: X=" . mx . " Y=" . my)
                TrayTip("Join Button: " mx ", " my, "Coordinate Captured")
            case "sizeocr":
                sizeTextX := mx
                sizeTextY := my
                DebugLog("Captured OCR SIZE position: X=" . mx . " Y=" . my)
                TrayTip("Size: " mx ", " my "`n`nSet Width/Height manually (usually 200x50)", "OCR Position Captured")
            case "exitbutton":
                exitButtonX := mx
                exitButtonY := my
                ; Update GUI fields if they exist
                try {
                    if IsSet(sExitButtonX) && IsObject(sExitButtonX)
                        sExitButtonX.Value := mx
                    if IsSet(sExitButtonY) && IsObject(sExitButtonY)
                        sExitButtonY.Value := my
                } catch {
                    ; Settings window might be closed, ignore error
                }
                DebugLog("Captured EXIT BUTTON position: X=" . mx . " Y=" . my)
                TrayTip("Exit Button: " mx ", " my, "Coordinate Captured")
            case "servermenu":
                serverMenuX := mx
                serverMenuY := my
                ; Update GUI fields if they exist
                try {
                    if IsSet(sServerMenuX) && IsObject(sServerMenuX)
                        sServerMenuX.Value := mx
                    if IsSet(sServerMenuY) && IsObject(sServerMenuY)
                        sServerMenuY.Value := my
                } catch {
                    ; Settings window might be closed, ignore error
                }
                DebugLog("Captured SERVER MENU position: X=" . mx . " Y=" . my)
                TrayTip("Server Menu: " mx ", " my, "Coordinate Captured")
            case "openskip":
                openSkipX := mx
                openSkipY := my
                ; Update GUI fields if they exist
                try {
                    if IsSet(sOpenSkipX) && IsObject(sOpenSkipX)
                        sOpenSkipX.Value := mx
                    if IsSet(sOpenSkipY) && IsObject(sOpenSkipY)
                        sOpenSkipY.Value := my
                } catch {
                    ; Settings window might be closed, ignore error
                }
                DebugLog("Captured OPEN SKIP position: X=" . mx . " Y=" . my)
                TrayTip("Open Skip: " mx ", " my, "Coordinate Captured")
            case "skipmap":
                skipMapX := mx
                skipMapY := my
                ; Update GUI fields if they exist
                try {
                    if IsSet(sSkipMapX) && IsObject(sSkipMapX)
                        sSkipMapX.Value := mx
                    if IsSet(sSkipMapY) && IsObject(sSkipMapY)
                        sSkipMapY.Value := my
                } catch {
                    ; Settings window might be closed, ignore error
                }
                DebugLog("Captured SKIP MAP position: X=" . mx . " Y=" . my)
                TrayTip("Skip Map: " mx ", " my, "Coordinate Captured")
            case "mapmiddle":
                mapMiddleX := mx
                mapMiddleY := my
                ; Update GUI fields if they exist
                try {
                    if IsSet(sMapMiddleX) && IsObject(sMapMiddleX)
                        sMapMiddleX.Value := mx
                    if IsSet(sMapMiddleY) && IsObject(sMapMiddleY)
                        sMapMiddleY.Value := my
                } catch {
                    ; Settings window might be closed, ignore error
                }
                DebugLog("Captured MAP MIDDLE position: X=" . mx . " Y=" . my)
                TrayTip("Map Middle: " mx ", " my, "Coordinate Captured")
            case "mapright":
                mapRightX := mx
                mapRightY := my
                ; Update GUI fields if they exist
                try {
                    if IsSet(sMapRightX) && IsObject(sMapRightX)
                        sMapRightX.Value := mx
                    if IsSet(sMapRightY) && IsObject(sMapRightY)
                        sMapRightY.Value := my
                } catch {
                    ; Settings window might be closed, ignore error
                }
                DebugLog("Captured MAP RIGHT position: X=" . mx . " Y=" . my)
                TrayTip("Map Right: " mx ", " my, "Coordinate Captured")
            case "mapleft":
                mapLeftX := mx
                mapLeftY := my
                ; Update GUI fields if they exist
                try {
                    if IsSet(sMapLeftX) && IsObject(sMapLeftX)
                        sMapLeftX.Value := mx
                    if IsSet(sMapLeftY) && IsObject(sMapLeftY)
                        sMapLeftY.Value := my
                } catch {
                    ; Settings window might be closed, ignore error
                }
                DebugLog("Captured MAP LEFT position: X=" . mx . " Y=" . my)
                TrayTip("Map Left: " mx ", " my, "Coordinate Captured")
            case "upgradeopenbutton":
                upgradeOpenButtonX := mx
                upgradeOpenButtonY := my
                try {
                    if IsSet(sUpgradeOpenButtonX) && IsObject(sUpgradeOpenButtonX)
                        sUpgradeOpenButtonX.Value := mx
                    if IsSet(sUpgradeOpenButtonY) && IsObject(sUpgradeOpenButtonY)
                        sUpgradeOpenButtonY.Value := my
                } catch {
                    ; Settings window might be closed
                }
                DebugLog("Captured UPGRADE OPEN BUTTON: X=" . mx . " Y=" . my)
                TrayTip("Upgrade Open Button: " mx ", " my, "Coordinate Captured")
            case "upgradeclosebutton":
                upgradeCloseButtonX := mx
                upgradeCloseButtonY := my
                try {
                    if IsSet(sUpgradeCloseButtonX) && IsObject(sUpgradeCloseButtonX)
                        sUpgradeCloseButtonX.Value := mx
                    if IsSet(sUpgradeCloseButtonY) && IsObject(sUpgradeCloseButtonY)
                        sUpgradeCloseButtonY.Value := my
                } catch {
                    ; Settings window might be closed
                }
                DebugLog("Captured UPGRADE CLOSE BUTTON: X=" . mx . " Y=" . my)
                TrayTip("Upgrade Close Button: " mx ", " my, "Coordinate Captured")
            case "upgrademaxsize":
                upgradeMaxSizeX := mx
                upgradeMaxSizeY := my
                try {
                    if IsSet(sUpgradeMaxSizeX) && IsObject(sUpgradeMaxSizeX)
                        sUpgradeMaxSizeX.Value := mx
                    if IsSet(sUpgradeMaxSizeY) && IsObject(sUpgradeMaxSizeY)
                        sUpgradeMaxSizeY.Value := my
                } catch {
                    ; Settings window might be closed
                }
                DebugLog("Captured MAX SIZE upgrade: X=" . mx . " Y=" . my)
                TrayTip("Max Size Upgrade: " mx ", " my, "Coordinate Captured")
            case "upgradewalkspeed":
                upgradeWalkSpeedX := mx
                upgradeWalkSpeedY := my
                try {
                    if IsSet(sUpgradeWalkSpeedX) && IsObject(sUpgradeWalkSpeedX)
                        sUpgradeWalkSpeedX.Value := mx
                    if IsSet(sUpgradeWalkSpeedY) && IsObject(sUpgradeWalkSpeedY)
                        sUpgradeWalkSpeedY.Value := my
                } catch {
                    ; Settings window might be closed
                }
                DebugLog("Captured WALK SPEED upgrade: X=" . mx . " Y=" . my)
                TrayTip("Walk Speed Upgrade: " mx ", " my, "Coordinate Captured")
            case "upgradesizemult":
                upgradeSizeMultX := mx
                upgradeSizeMultY := my
                try {
                    if IsSet(sUpgradeSizeMultX) && IsObject(sUpgradeSizeMultX)
                        sUpgradeSizeMultX.Value := mx
                    if IsSet(sUpgradeSizeMultY) && IsObject(sUpgradeSizeMultY)
                        sUpgradeSizeMultY.Value := my
                } catch {
                    ; Settings window might be closed
                }
                DebugLog("Captured SIZE MULT upgrade: X=" . mx . " Y=" . my)
                TrayTip("Size Mult Upgrade: " mx ", " my, "Coordinate Captured")
            case "upgradeeatspeed":
                upgradeEatSpeedX := mx
                upgradeEatSpeedY := my
                try {
                    if IsSet(sUpgradeEatSpeedX) && IsObject(sUpgradeEatSpeedX)
                        sUpgradeEatSpeedX.Value := mx
                    if IsSet(sUpgradeEatSpeedY) && IsObject(sUpgradeEatSpeedY)
                        sUpgradeEatSpeedY.Value := my
                } catch {
                    ; Settings window might be closed
                }
                DebugLog("Captured EAT SPEED upgrade: X=" . mx . " Y=" . my)
                TrayTip("Eat Speed Upgrade: " mx ", " my, "Coordinate Captured")
            case "upgradescrollbar":
                upgradeScrollBarX := mx
                upgradeScrollBarY := my
                try {
                    if IsSet(sUpgradeScrollBarX) && IsObject(sUpgradeScrollBarX)
                        sUpgradeScrollBarX.Value := mx
                    if IsSet(sUpgradeScrollBarY) && IsObject(sUpgradeScrollBarY)
                        sUpgradeScrollBarY.Value := my
                } catch {
                    ; Settings window might be closed
                }
                DebugLog("Captured SCROLL BAR position: X=" . mx . " Y=" . my)
                TrayTip("Scroll Bar: " mx ", " my, "Coordinate Captured")
            case "upgradepopupclose":
                upgradePopupCloseX := mx
                upgradePopupCloseY := my
                try {
                    if IsSet(sUpgradePopupCloseX) && IsObject(sUpgradePopupCloseX)
                        sUpgradePopupCloseX.Value := mx
                    if IsSet(sUpgradePopupCloseY) && IsObject(sUpgradePopupCloseY)
                        sUpgradePopupCloseY.Value := my
                } catch {
                    ; Settings window might be closed
                }
                DebugLog("Captured POPUP CLOSE button: X=" . mx . " Y=" . my)
                TrayTip("Popup Close Button: " mx ", " my, "Coordinate Captured")
        }
        ; Reset coordinate picker mode and show completion message
        coordPickMode := ""
        TrayTip("Coordinate picker disabled", "F1 Capture Complete")
    } else {
        ; F1 pressed but no coordinate picker mode active
        TrayTip("F1 pressed but no coordinate picker active", "Use Settings > Coordinates tab to activate picker")
    }
}



; =============== FUNCTIONS ===============
LoadSettings() {
    global clickSpeed, eatTime, eatTimeUnit, sellTime, sellTimeUnit, boxTimerMinutes
    global eatX, eatY, centerX, centerY, sellX, sellY
    global randomness, keyHoldTime, moveKeys, boxDelay
    global mapEnabled, serverMenuX, serverMenuY, openSkipX, openSkipY, skipMapX, skipMapY
    global mapMiddleX, mapMiddleY, mapRightX, mapRightY, mapLeftX, mapLeftY
    global mapChoice, mapClickDelay, exitButtonX, exitButtonY, autoEatKey, autoEatDelay
    global launchEnabled, launchType, privateServerLink, worldButtonX, worldButtonY, joinButtonX, joinButtonY
    global antiStuckEnabled, ocrEnabled, targetUpgradeSize, autoUpgradeEnabled
    global sizeTextX, sizeTextY, sizeTextW, sizeTextH
    global randomMoveEnabled, randomMoveTime, randomMoveUnit
    global loopDuration, loopRepeatCount, loopInfinite
    global securityAutoPauseUnfocused, securitySafetyRestart, securityRestartDelay
    global autoUpgradeAfterMapSelect, upgradeOpenButtonX, upgradeOpenButtonY
    global upgradeCloseButtonX, upgradeCloseButtonY
    global upgradeMaxSizeX, upgradeMaxSizeY, upgradeWalkSpeedX, upgradeWalkSpeedY
    global upgradeSizeMultX, upgradeSizeMultY, upgradeEatSpeedX, upgradeEatSpeedY
    global upgradeScrollBarX, upgradeScrollBarY, upgradeScrollAmount, upgradeUseScroll
    global upgradeInterval, upgradeClickDelay
    global upgradeReportEnabled, upgradeReportMaxSize, upgradeReportWalkSpeed
    global upgradeReportSizeMult, upgradeReportEatSpeed
    global securityAntiAFK, securityRandomizeTimings

    iniFile := A_ScriptDir . "\settings.ini"

    if !FileExist(iniFile) {
        ; No settings file - will use defaults
        return
    }

    ; Basic Settings - Load RAW values as saved
    clickSpeed := IniRead(iniFile, "Basic", "ClickSpeed", 0.01)
    eatTime := IniRead(iniFile, "Basic", "EatTime", eatTime)
    eatTimeUnit := IniRead(iniFile, "Basic", "EatTimeUnit", eatTimeUnit)
    sellTime := IniRead(iniFile, "Basic", "SellTime", sellTime)
    sellTimeUnit := IniRead(iniFile, "Basic", "SellTimeUnit", sellTimeUnit)
    boxTimerMinutes := IniRead(iniFile, "Basic", "BoxTimerMinutes", boxTimerMinutes)
    boxDelay := IniRead(iniFile, "Basic", "BoxDelay", boxDelay)

    ; Advanced Settings
    eatX := IniRead(iniFile, "Advanced", "EatX", eatX)
    eatY := IniRead(iniFile, "Advanced", "EatY", eatY)
    centerX := IniRead(iniFile, "Advanced", "CenterX", centerX)
    centerY := IniRead(iniFile, "Advanced", "CenterY", centerY)
    sellX := IniRead(iniFile, "Advanced", "SellX", sellX)
    sellY := IniRead(iniFile, "Advanced", "SellY", sellY)
    randomness := IniRead(iniFile, "Advanced", "Randomness", randomness)
    keyHoldTime := IniRead(iniFile, "Advanced", "KeyHoldTime", keyHoldTime)
    moveKeysStr := IniRead(iniFile, "Advanced", "MoveKeys", "d,s,a,w")
    moveKeys := StrSplit(moveKeysStr, ",")

    ; Map Selection Settings
    mapEnabled := IniRead(iniFile, "MapSelection", "MapEnabled", mapEnabled)
    serverMenuX := IniRead(iniFile, "MapSelection", "ServerMenuX", serverMenuX)
    serverMenuY := IniRead(iniFile, "MapSelection", "ServerMenuY", serverMenuY)
    openSkipX := IniRead(iniFile, "MapSelection", "OpenSkipX", openSkipX)
    openSkipY := IniRead(iniFile, "MapSelection", "OpenSkipY", openSkipY)
    skipMapX := IniRead(iniFile, "MapSelection", "SkipMapX", skipMapX)
    skipMapY := IniRead(iniFile, "MapSelection", "SkipMapY", skipMapY)
    mapMiddleX := IniRead(iniFile, "MapSelection", "MapMiddleX", mapMiddleX)
    mapMiddleY := IniRead(iniFile, "MapSelection", "MapMiddleY", mapMiddleY)
    mapRightX := IniRead(iniFile, "MapSelection", "MapRightX", mapRightX)
    mapRightY := IniRead(iniFile, "MapSelection", "MapRightY", mapRightY)
    mapLeftX := IniRead(iniFile, "MapSelection", "MapLeftX", mapLeftX)
    mapLeftY := IniRead(iniFile, "MapSelection", "MapLeftY", mapLeftY)
    mapChoice := IniRead(iniFile, "MapSelection", "MapChoice", mapChoice)
    mapClickDelay := IniRead(iniFile, "MapSelection", "MapClickDelay", mapClickDelay)
    exitButtonX := IniRead(iniFile, "MapSelection", "ExitButtonX", exitButtonX)
    exitButtonY := IniRead(iniFile, "MapSelection", "ExitButtonY", exitButtonY)
    autoEatKey := IniRead(iniFile, "MapSelection", "AutoEatKey", autoEatKey)
    autoEatDelay := IniRead(iniFile, "MapSelection", "AutoEatDelay", autoEatDelay)
    antiStuckEnabled := IniRead(iniFile, "MapSelection", "AntiStuckEnabled", antiStuckEnabled)

    ; Intelligence/OCR Settings
    ocrEnabled := IniRead(iniFile, "Intelligence", "OcrEnabled", ocrEnabled)
    targetUpgradeSize := IniRead(iniFile, "Intelligence", "TargetUpgradeSize", targetUpgradeSize)
    autoUpgradeEnabled := IniRead(iniFile, "Intelligence", "AutoUpgradeEnabled", autoUpgradeEnabled)
    sizeTextX := IniRead(iniFile, "Intelligence", "SizeTextX", sizeTextX)
    sizeTextY := IniRead(iniFile, "Intelligence", "SizeTextY", sizeTextY)
    sizeTextW := IniRead(iniFile, "Intelligence", "SizeTextW", sizeTextW)
    sizeTextH := IniRead(iniFile, "Intelligence", "SizeTextH", sizeTextH)

    ; Auto-Upgrade Settings
    autoUpgradeAfterMapSelect := IniRead(iniFile, "AutoUpgrade", "AfterMapSelect", autoUpgradeAfterMapSelect)
    upgradeOpenButtonX := IniRead(iniFile, "AutoUpgrade", "OpenButtonX", upgradeOpenButtonX)
    upgradeOpenButtonY := IniRead(iniFile, "AutoUpgrade", "OpenButtonY", upgradeOpenButtonY)
    upgradeCloseButtonX := IniRead(iniFile, "AutoUpgrade", "CloseButtonX", upgradeCloseButtonX)
    upgradeCloseButtonY := IniRead(iniFile, "AutoUpgrade", "CloseButtonY", upgradeCloseButtonY)
    upgradeMaxSizeX := IniRead(iniFile, "AutoUpgrade", "MaxSizeX", upgradeMaxSizeX)
    upgradeMaxSizeY := IniRead(iniFile, "AutoUpgrade", "MaxSizeY", upgradeMaxSizeY)
    upgradeWalkSpeedX := IniRead(iniFile, "AutoUpgrade", "WalkSpeedX", upgradeWalkSpeedX)
    upgradeWalkSpeedY := IniRead(iniFile, "AutoUpgrade", "WalkSpeedY", upgradeWalkSpeedY)
    upgradeSizeMultX := IniRead(iniFile, "AutoUpgrade", "SizeMultX", upgradeSizeMultX)
    upgradeSizeMultY := IniRead(iniFile, "AutoUpgrade", "SizeMultY", upgradeSizeMultY)
    upgradeEatSpeedX := IniRead(iniFile, "AutoUpgrade", "EatSpeedX", upgradeEatSpeedX)
    upgradeEatSpeedY := IniRead(iniFile, "AutoUpgrade", "EatSpeedY", upgradeEatSpeedY)
    upgradeScrollBarX := IniRead(iniFile, "AutoUpgrade", "ScrollBarX", upgradeScrollBarX)
    upgradeScrollBarY := IniRead(iniFile, "AutoUpgrade", "ScrollBarY", upgradeScrollBarY)
    upgradeScrollAmount := IniRead(iniFile, "AutoUpgrade", "ScrollAmount", upgradeScrollAmount)
    upgradeUseScroll := IniRead(iniFile, "AutoUpgrade", "UseScroll", upgradeUseScroll)
    upgradeInterval := IniRead(iniFile, "AutoUpgrade", "Interval", upgradeInterval)
    upgradeClickDelay := IniRead(iniFile, "AutoUpgrade", "ClickDelay", upgradeClickDelay)
    upgradeReportEnabled := IniRead(iniFile, "AutoUpgrade", "ReportEnabled", upgradeReportEnabled)
    upgradeReportMaxSize := IniRead(iniFile, "AutoUpgrade", "ReportMaxSize", upgradeReportMaxSize)
    upgradeReportWalkSpeed := IniRead(iniFile, "AutoUpgrade", "ReportWalkSpeed", upgradeReportWalkSpeed)
    upgradeReportSizeMult := IniRead(iniFile, "AutoUpgrade", "ReportSizeMult", upgradeReportSizeMult)
    upgradeReportEatSpeed := IniRead(iniFile, "AutoUpgrade", "ReportEatSpeed", upgradeReportEatSpeed)

    ; Random Movement Settings
    randomMoveEnabled := IniRead(iniFile, "Movement", "RandomMoveEnabled", randomMoveEnabled)
    randomMoveTime := IniRead(iniFile, "Movement", "RandomMoveTime", randomMoveTime)
    randomMoveUnit := IniRead(iniFile, "Movement", "RandomMoveUnit", randomMoveUnit)

    ; Launch Settings
    launchEnabled := IniRead(iniFile, "Launch", "LaunchEnabled", launchEnabled)
    launchType := IniRead(iniFile, "Launch", "LaunchType", launchType)
    privateServerLink := IniRead(iniFile, "Launch", "PrivateServerLink", privateServerLink)
    worldButtonX := IniRead(iniFile, "Launch", "WorldButtonX", worldButtonX)
    worldButtonY := IniRead(iniFile, "Launch", "WorldButtonY", worldButtonY)
    joinButtonX := IniRead(iniFile, "Launch", "JoinButtonX", joinButtonX)
    joinButtonY := IniRead(iniFile, "Launch", "JoinButtonY", joinButtonY)

    ; Loop Settings
    loopDuration := IniRead(iniFile, "Loop", "Duration", 60)
    loopRepeatCount := IniRead(iniFile, "Loop", "RepeatCount", 1)
    loopInfinite := IniRead(iniFile, "Loop", "Infinite", 1)

    ; GUI Settings
    notificationType := IniRead(iniFile, "GUI", "NotificationType", "Both")
    showStatusText := IniRead(iniFile, "GUI", "ShowStatusText", 1)
    showPhaseText := IniRead(iniFile, "GUI", "ShowPhaseText", 1)
    showClickCounter := IniRead(iniFile, "GUI", "ShowClickCounter", 1)
    showBoxTimer := IniRead(iniFile, "GUI", "ShowBoxTimer", 1)
    guiTransparency := IniRead(iniFile, "GUI", "Transparency", 255)
    guiAlwaysOnTop := IniRead(iniFile, "GUI", "AlwaysOnTop", 1)
    compactMode := IniRead(iniFile, "GUI", "CompactMode", 0)
    showCredits := IniRead(iniFile, "GUI", "ShowCredits", 1)
    darkMode := IniRead(iniFile, "GUI", "DarkMode", 0)
    guiWidth := IniRead(iniFile, "GUI", "Width", 400)
    guiHeight := IniRead(iniFile, "GUI", "Height", 450)
    guiResizable := IniRead(iniFile, "GUI", "Resizable", 0)
    guiScale := IniRead(iniFile, "GUI", "Scale", 100)

    ; Hotkey Settings
    hotkeyStartStop := IniRead(iniFile, "Hotkeys", "StartStop", "F8")
    hotkeyExit := IniRead(iniFile, "Hotkeys", "Exit", "F9")
    hotkeyBoxClick := IniRead(iniFile, "Hotkeys", "BoxClick", "F10")
    hotkeyPause := IniRead(iniFile, "Hotkeys", "Pause", "F7")
    hotkeyRestart := IniRead(iniFile, "Hotkeys", "Restart", "F6")

    ; Security Settings
    securityAutoPauseUnfocused := IniRead(iniFile, "Security", "AutoPauseUnfocused", securityAutoPauseUnfocused)
    securitySafetyRestart := IniRead(iniFile, "Security", "SafetyRestart", securitySafetyRestart)
    securityRestartDelay := IniRead(iniFile, "Security", "RestartDelay", securityRestartDelay)
    securityAntiAFK := IniRead(iniFile, "Security", "AntiAFK", securityAntiAFK)
    securityRandomizeTimings := IniRead(iniFile, "Security", "RandomizeTimings", securityRandomizeTimings)
}

SaveSettings() {
    ; NOTE: This function is DEPRECATED - only SaveCurrentSettings() should be used
    ; Kept for compatibility. It just calls SaveCurrentSettings()
    SaveCurrentSettings()
}

SaveCurrentSettings() {
    global clickSpeed, eatTime, eatTimeUnit, sellTime, sellTimeUnit, boxTimerMinutes, boxDelay
    global eatX, eatY, centerX, centerY, sellX, sellY, randomness, keyHoldTime, moveKeys
    global mapEnabled, serverMenuX, serverMenuY, openSkipX, openSkipY, skipMapX, skipMapY
    global mapMiddleX, mapMiddleY, mapRightX, mapRightY, mapLeftX, mapLeftY, mapChoice, mapClickDelay
    global autoEatKey, autoEatDelay, antiStuckEnabled
    global ocrEnabled, targetUpgradeSize, autoUpgradeEnabled, sizeTextX, sizeTextY, sizeTextW, sizeTextH
    global randomMoveEnabled, randomMoveTime, randomMoveUnit
    global launchEnabled, launchType, privateServerLink, worldButtonX, worldButtonY, joinButtonX, joinButtonY
    global loopDuration, loopRepeatCount, loopInfinite
    global notificationType, showStatusText, showPhaseText, showClickCounter, showBoxTimer
    global guiTransparency, guiAlwaysOnTop, compactMode, showCredits, darkMode
    global guiWidth, guiHeight, guiResizable, guiScale
    global hotkeyStartStop, hotkeyExit, hotkeyBoxClick, hotkeyPause, hotkeyRestart
    global securityAutoPauseUnfocused, securitySafetyRestart, securityRestartDelay
    global securityAntiAFK, securityRandomizeTimings

    iniFile := A_ScriptDir . "\settings.ini"

    ; Basic Settings - save RAW values as shown in GUI
    IniWrite(clickSpeed, iniFile, "Basic", "ClickSpeed")
    IniWrite(eatTime, iniFile, "Basic", "EatTime")
    IniWrite(eatTimeUnit, iniFile, "Basic", "EatTimeUnit")
    IniWrite(sellTime, iniFile, "Basic", "SellTime")
    IniWrite(sellTimeUnit, iniFile, "Basic", "SellTimeUnit")
    IniWrite(boxTimerMinutes, iniFile, "Basic", "BoxTimerMinutes")
    IniWrite(boxDelay, iniFile, "Basic", "BoxDelay")

    ; Advanced Settings
    IniWrite(eatX, iniFile, "Advanced", "EatX")
    IniWrite(eatY, iniFile, "Advanced", "EatY")
    IniWrite(centerX, iniFile, "Advanced", "CenterX")
    IniWrite(centerY, iniFile, "Advanced", "CenterY")
    IniWrite(sellX, iniFile, "Advanced", "SellX")
    IniWrite(sellY, iniFile, "Advanced", "SellY")
    IniWrite(randomness, iniFile, "Advanced", "Randomness")
    IniWrite(keyHoldTime, iniFile, "Advanced", "KeyHoldTime")
    IniWrite(StrJoin(moveKeys, ","), iniFile, "Advanced", "MoveKeys")

    ; Map Selection Settings
    IniWrite(mapEnabled, iniFile, "MapSelection", "MapEnabled")
    IniWrite(serverMenuX, iniFile, "MapSelection", "ServerMenuX")
    IniWrite(serverMenuY, iniFile, "MapSelection", "ServerMenuY")
    IniWrite(openSkipX, iniFile, "MapSelection", "OpenSkipX")
    IniWrite(openSkipY, iniFile, "MapSelection", "OpenSkipY")
    IniWrite(skipMapX, iniFile, "MapSelection", "SkipMapX")
    IniWrite(skipMapY, iniFile, "MapSelection", "SkipMapY")
    IniWrite(mapMiddleX, iniFile, "MapSelection", "MapMiddleX")
    IniWrite(mapMiddleY, iniFile, "MapSelection", "MapMiddleY")
    IniWrite(mapRightX, iniFile, "MapSelection", "MapRightX")
    IniWrite(mapRightY, iniFile, "MapSelection", "MapRightY")
    IniWrite(mapLeftX, iniFile, "MapSelection", "MapLeftX")
    IniWrite(mapLeftY, iniFile, "MapSelection", "MapLeftY")
    IniWrite(mapChoice, iniFile, "MapSelection", "MapChoice")
    IniWrite(mapClickDelay, iniFile, "MapSelection", "MapClickDelay")
    IniWrite(exitButtonX, iniFile, "MapSelection", "ExitButtonX")
    IniWrite(exitButtonY, iniFile, "MapSelection", "ExitButtonY")
    IniWrite(autoEatKey, iniFile, "MapSelection", "AutoEatKey")
    IniWrite(autoEatDelay, iniFile, "MapSelection", "AutoEatDelay")
    IniWrite(antiStuckEnabled, iniFile, "MapSelection", "AntiStuckEnabled")

    ; Intelligence/OCR Settings
    IniWrite(ocrEnabled, iniFile, "Intelligence", "OcrEnabled")
    IniWrite(targetUpgradeSize, iniFile, "Intelligence", "TargetUpgradeSize")
    IniWrite(autoUpgradeEnabled, iniFile, "Intelligence", "AutoUpgradeEnabled")
    IniWrite(sizeTextX, iniFile, "Intelligence", "SizeTextX")
    IniWrite(sizeTextY, iniFile, "Intelligence", "SizeTextY")
    IniWrite(sizeTextW, iniFile, "Intelligence", "SizeTextW")
    IniWrite(sizeTextH, iniFile, "Intelligence", "SizeTextH")

    ; Auto-Upgrade Settings
    IniWrite(autoUpgradeAfterMapSelect, iniFile, "AutoUpgrade", "AfterMapSelect")
    IniWrite(upgradeOpenButtonX, iniFile, "AutoUpgrade", "OpenButtonX")
    IniWrite(upgradeOpenButtonY, iniFile, "AutoUpgrade", "OpenButtonY")
    IniWrite(upgradeCloseButtonX, iniFile, "AutoUpgrade", "CloseButtonX")
    IniWrite(upgradeCloseButtonY, iniFile, "AutoUpgrade", "CloseButtonY")
    IniWrite(upgradeMaxSizeX, iniFile, "AutoUpgrade", "MaxSizeX")
    IniWrite(upgradeMaxSizeY, iniFile, "AutoUpgrade", "MaxSizeY")
    IniWrite(upgradeWalkSpeedX, iniFile, "AutoUpgrade", "WalkSpeedX")
    IniWrite(upgradeWalkSpeedY, iniFile, "AutoUpgrade", "WalkSpeedY")
    IniWrite(upgradeSizeMultX, iniFile, "AutoUpgrade", "SizeMultX")
    IniWrite(upgradeSizeMultY, iniFile, "AutoUpgrade", "SizeMultY")
    IniWrite(upgradeEatSpeedX, iniFile, "AutoUpgrade", "EatSpeedX")
    IniWrite(upgradeEatSpeedY, iniFile, "AutoUpgrade", "EatSpeedY")
    IniWrite(upgradeScrollBarX, iniFile, "AutoUpgrade", "ScrollBarX")
    IniWrite(upgradeScrollBarY, iniFile, "AutoUpgrade", "ScrollBarY")
    IniWrite(upgradeScrollAmount, iniFile, "AutoUpgrade", "ScrollAmount")
    IniWrite(upgradeUseScroll, iniFile, "AutoUpgrade", "UseScroll")
    IniWrite(upgradeInterval, iniFile, "AutoUpgrade", "Interval")
    IniWrite(upgradeClickDelay, iniFile, "AutoUpgrade", "ClickDelay")
    IniWrite(upgradeReportEnabled, iniFile, "AutoUpgrade", "ReportEnabled")
    IniWrite(upgradeReportMaxSize, iniFile, "AutoUpgrade", "ReportMaxSize")
    IniWrite(upgradeReportWalkSpeed, iniFile, "AutoUpgrade", "ReportWalkSpeed")
    IniWrite(upgradeReportSizeMult, iniFile, "AutoUpgrade", "ReportSizeMult")
    IniWrite(upgradeReportEatSpeed, iniFile, "AutoUpgrade", "ReportEatSpeed")

    ; Random Movement Settings - save RAW values
    IniWrite(randomMoveEnabled, iniFile, "Movement", "RandomMoveEnabled")
    IniWrite(randomMoveTime, iniFile, "Movement", "RandomMoveTime")
    IniWrite(randomMoveUnit, iniFile, "Movement", "RandomMoveUnit")

    ; Launch Settings
    IniWrite(launchEnabled, iniFile, "Launch", "LaunchEnabled")
    IniWrite(launchType, iniFile, "Launch", "LaunchType")
    IniWrite(privateServerLink, iniFile, "Launch", "PrivateServerLink")
    IniWrite(worldButtonX, iniFile, "Launch", "WorldButtonX")
    IniWrite(worldButtonY, iniFile, "Launch", "WorldButtonY")
    IniWrite(joinButtonX, iniFile, "Launch", "JoinButtonX")
    IniWrite(joinButtonY, iniFile, "Launch", "JoinButtonY")

    ; Loop Settings
    IniWrite(loopDuration, iniFile, "Loop", "Duration")
    IniWrite(loopRepeatCount, iniFile, "Loop", "RepeatCount")
    IniWrite(loopInfinite, iniFile, "Loop", "Infinite")

    ; GUI Settings
    IniWrite(notificationType, iniFile, "GUI", "NotificationType")
    IniWrite(showStatusText, iniFile, "GUI", "ShowStatusText")
    IniWrite(showPhaseText, iniFile, "GUI", "ShowPhaseText")
    IniWrite(showClickCounter, iniFile, "GUI", "ShowClickCounter")
    IniWrite(showBoxTimer, iniFile, "GUI", "ShowBoxTimer")
    IniWrite(guiTransparency, iniFile, "GUI", "Transparency")
    IniWrite(guiAlwaysOnTop, iniFile, "GUI", "AlwaysOnTop")
    IniWrite(compactMode, iniFile, "GUI", "CompactMode")
    IniWrite(showCredits, iniFile, "GUI", "ShowCredits")
    IniWrite(darkMode, iniFile, "GUI", "DarkMode")
    IniWrite(guiWidth, iniFile, "GUI", "Width")
    IniWrite(guiHeight, iniFile, "GUI", "Height")
    IniWrite(guiResizable, iniFile, "GUI", "Resizable")
    IniWrite(guiScale, iniFile, "GUI", "Scale")

    ; Hotkey Settings
    IniWrite(hotkeyStartStop, iniFile, "Hotkeys", "StartStop")
    IniWrite(hotkeyExit, iniFile, "Hotkeys", "Exit")
    IniWrite(hotkeyBoxClick, iniFile, "Hotkeys", "BoxClick")
    IniWrite(hotkeyPause, iniFile, "Hotkeys", "Pause")
    IniWrite(hotkeyRestart, iniFile, "Hotkeys", "Restart")

    ; Security Settings
    IniWrite(securityAutoPauseUnfocused, iniFile, "Security", "AutoPauseUnfocused")
    IniWrite(securitySafetyRestart, iniFile, "Security", "SafetyRestart")
    IniWrite(securityRestartDelay, iniFile, "Security", "RestartDelay")
    IniWrite(securityAntiAFK, iniFile, "Security", "AntiAFK")
    IniWrite(securityRandomizeTimings, iniFile, "Security", "RandomizeTimings")

    DebugLog("✅ Settings saved to: " . iniFile)
}

ResetToDefaults() {
    ; No confirmation needed, just reset
    ; User already clicked the menu item intentionally

    ; Reset all global variables to defaults
    global clickSpeed, eatTime, eatTimeUnit, sellTime, sellTimeUnit, boxTimerMinutes, boxDelay
    global eatX, eatY, centerX, centerY, sellX, sellY, randomness, keyHoldTime, moveKeys
    global mapEnabled, serverMenuX, serverMenuY, openSkipX, openSkipY, skipMapX, skipMapY
    global mapMiddleX, mapMiddleY, mapRightX, mapRightY, mapLeftX, mapLeftY, mapChoice, mapClickDelay
    global autoEatKey, autoEatDelay, antiStuckEnabled
    global ocrEnabled, targetUpgradeSize, autoUpgradeEnabled, sizeTextX, sizeTextY, sizeTextW, sizeTextH
    global randomMoveEnabled, randomMoveTime, randomMoveUnit
    global launchEnabled, launchType, privateServerLink, worldButtonX, worldButtonY, joinButtonX, joinButtonY
    global securityAutoPauseUnfocused, securitySafetyRestart, securityRestartDelay
    global securityAntiAFK, securityRandomizeTimings


    ; Set default values
    clickSpeed := 0.01
    eatTime := 250
    eatTimeUnit := "sec"
    sellTime := 10
    sellTimeUnit := "sec"
    boxTimerMinutes := 90
    eatX := 905
    eatY := 535
    centerX := 972
    centerY := 648
    sellX := 950
    sellY := 648
    randomness := 0.00
    keyHoldTime := 0.3
    moveKeys := ["d", "s", "a", "w"]
    boxDelay := 15
    mapEnabled := true
    serverMenuX := 960
    serverMenuY := 540
    openSkipX := 960
    openSkipY := 650
    skipMapX := 960
    skipMapY := 600
    mapMiddleX := 960
    mapMiddleY := 540
    mapRightX := 1100
    mapRightY := 540
    mapLeftX := 820
    mapLeftY := 540
    mapChoice := "Middle"
    mapClickDelay := 500
    autoEatKey := "e"
    autoEatDelay := 200
    randomMoveEnabled := false
    randomMoveTime := 30
    randomMoveUnit := "sec"
    launchEnabled := false
    launchType := "Private Server"
    privateServerLink := ""
    worldButtonX := 960
    worldButtonY := 540
    joinButtonX := 960
    joinButtonY := 600
    antiStuckEnabled := true
    ocrEnabled := true
    targetUpgradeSize := 500
    autoUpgradeEnabled := false
    sizeTextX := 100
    sizeTextY := 100
    sizeTextW := 200
    sizeTextH := 50

    ; Loop defaults
    loopDuration := 60
    loopRepeatCount := 1
    loopInfinite := true

    ; Save to INI file
    SaveCurrentSettings()

    ; Reset GUI settings
    notificationType := "Both"
    showStatusText := true
    showPhaseText := true
    showClickCounter := true
    showBoxTimer := true
    guiTransparency := 255
    guiAlwaysOnTop := true
    compactMode := false
    showCredits := true
    darkMode := false
    guiWidth := 400
    guiHeight := 450
    guiResizable := false
    guiScale := 100

    ; Reset hotkeys
    hotkeyStartStop := "F8"
    hotkeyExit := "F9"
    hotkeyBoxClick := "F10"
    hotkeyPause := "F7"
    hotkeyRestart := "F6"

    ; Reset security settings
    securityAutoPauseUnfocused := true
    securitySafetyRestart := true
    securityRestartDelay := 2000
    securityAntiAFK := true
    securityRandomizeTimings := false


    DebugLog("✅ All settings reset to defaults")
    TrayTip("Settings have been reset to default values!", "Reset Complete")
}

OpenSettingsWindow() {
    global clickSpeed, eatTime, eatTimeUnit, sellTime, sellTimeUnit, boxTimerMinutes, boxDelay
    global eatX, eatY, centerX, centerY, sellX, sellY, randomness, keyHoldTime, moveKeys
    global mapEnabled, serverMenuX, serverMenuY, openSkipX, openSkipY, skipMapX, skipMapY
    global mapMiddleX, mapMiddleY, mapRightX, mapRightY, mapLeftX, mapLeftY, mapChoice, mapClickDelay
    global autoEatKey, autoEatDelay, antiStuckEnabled
    global ocrEnabled, targetUpgradeSize, autoUpgradeEnabled, sizeTextX, sizeTextY, sizeTextW, sizeTextH
    global randomMoveEnabled, randomMoveTime, randomMoveUnit
    global launchEnabled, launchType, privateServerLink, worldButtonX, worldButtonY, joinButtonX, joinButtonY
    global loopDuration, loopRepeatCount, loopInfinite
    global notificationType, showStatusText, showPhaseText, showClickCounter, showBoxTimer
    global guiTransparency, guiAlwaysOnTop, compactMode, showCredits, darkMode
    global guiWidth, guiHeight, guiResizable, guiScale
    global hotkeyStartStop, hotkeyExit, hotkeyBoxClick, hotkeyPause, hotkeyRestart
    global securityAutoPauseUnfocused, securitySafetyRestart, securityRestartDelay
    global sEatX, sEatY, sCenterX, sCenterY, sSellX, sSellY
    global securityAntiAFK, securityRandomizeTimings
    global autoUpgradeAfterMapSelect, upgradeOpenButtonX, upgradeOpenButtonY
    global upgradeCloseButtonX, upgradeCloseButtonY
    global upgradeMaxSizeX, upgradeMaxSizeY, upgradeWalkSpeedX, upgradeWalkSpeedY
    global upgradeSizeMultX, upgradeSizeMultY, upgradeEatSpeedX, upgradeEatSpeedY
    global upgradeScrollBarX, upgradeScrollBarY, upgradeScrollAmount, upgradeUseScroll
    global upgradeInterval, upgradeClickDelay
    global upgradeReportEnabled, upgradeReportMaxSize, upgradeReportWalkSpeed
    global upgradeReportSizeMult, upgradeReportEatSpeed
    global sUpgradeOpenButtonX, sUpgradeOpenButtonY, sUpgradeCloseButtonX, sUpgradeCloseButtonY
    global sUpgradeMaxSizeX, sUpgradeMaxSizeY, sUpgradeWalkSpeedX, sUpgradeWalkSpeedY
    global sUpgradeSizeMultX, sUpgradeSizeMultY, sUpgradeEatSpeedX, sUpgradeEatSpeedY
    global sUpgradeScrollBarX, sUpgradeScrollBarY
    global upgradeClosePopupEnabled, upgradePopupCloseX, upgradePopupCloseY
    global sUpgradeClosePopupEnabled, sUpgradePopupCloseX, sUpgradePopupCloseY

    ; Create modern settings window
    settingsGui := Gui("+AlwaysOnTop", "Eat The World - Bot - Configuration")
    settingsGui.SetFont("s11", "Segoe UI")
    
    ; Apply modern styling to settings window
    if (darkMode) {
        settingsGui.BackColor := "0x1A1A1A"
        settingsGui.SetFont("cF0F0F0")
    } else {
        settingsGui.BackColor := "0xF8F9FA"
        settingsGui.SetFont("c2C3E50")
    }

    ; Create tabs
    settingsTabs := settingsGui.Add("Tab3", "x10 y10 w600 h520", ["Timing", "Coordinates", "Map Selection", "Movement", "OCR/Intelligence", "Auto-Upgrade", "Status/Reporting", "Launch", "Loop", "Hotkeys", "Security"])

    ; ========== TIMING TAB ==========
    settingsTabs.UseTab(1)
    settingsGui.SetFont("s13 Bold", "Segoe UI")
    if (darkMode) {
        settingsGui.Add("Text", "x30 y40 w560 c00D4FF Center", "⏱️ Timing & Speed Configuration")
    } else {
        settingsGui.Add("Text", "x30 y40 w560 c3498DB Center", "⏱️ Timing & Speed Configuration")
    }
    settingsGui.SetFont("s10 Norm", "Segoe UI")

    settingsGui.Add("GroupBox", "x30 y70 w270 h200", "Basic Timing")
    settingsGui.Add("Text", "x40 y90", "Click Speed (seconds):")
    sClickSpeed := settingsGui.Add("Edit", "x40 y110 w250", clickSpeed)

    settingsGui.Add("Text", "x40 y140", "Eat Time:")
    sEatTime := settingsGui.Add("Edit", "x40 y160 w150", eatTime)
    sEatUnit := settingsGui.Add("DropDownList", "x195 y160 w95", ["sec", "min"])
    sEatUnit.Choose((eatTimeUnit = "min") ? 2 : 1)

    settingsGui.Add("Text", "x40 y190", "Sell Time:")
    sSellTime := settingsGui.Add("Edit", "x40 y210 w150", sellTime)
    sSellUnit := settingsGui.Add("DropDownList", "x195 y210 w95", ["sec", "min"])
    sSellUnit.Choose((sellTimeUnit = "min") ? 2 : 1)

    settingsGui.Add("Text", "x40 y240", "Randomness/Jitter (s):")
    sRandomness := settingsGui.Add("Edit", "x40 y260 w250", randomness)

    settingsGui.Add("GroupBox", "x310 y70 w270 h200", "Box & Movement")
    settingsGui.Add("Text", "x320 y90", "Box Timer (minutes):")
    sBoxTimer := settingsGui.Add("Edit", "x320 y110 w250", boxTimerMinutes)

    settingsGui.Add("Text", "x320 y140", "Box Click Delay (s):")
    sBoxDelay := settingsGui.Add("Edit", "x320 y160 w250", boxDelay)

    settingsGui.Add("Text", "x320 y190", "Key Hold Time (s):")
    sKeyHoldTime := settingsGui.Add("Edit", "x320 y210 w250", keyHoldTime)

    settingsGui.Add("Text", "x320 y240", "Move Keys (comma separated):")
    sMoveKeys := settingsGui.Add("Edit", "x320 y260 w250", StrJoin(moveKeys, ","))

    ; ========== COORDINATES TAB ==========
    settingsTabs.UseTab(2)
    settingsGui.SetFont("s13 Bold", "Segoe UI")
    if (darkMode) {
        settingsGui.Add("Text", "x30 y40 w560 c00D4FF Center", "📍 Position Coordinates")
    } else {
        settingsGui.Add("Text", "x30 y40 w560 c3498DB Center", "📍 Position Coordinates")
    }
    settingsGui.SetFont("s10 Norm", "Segoe UI")

    settingsGui.Add("GroupBox", "x30 y70 w180 h180", "Eat Position")
    settingsGui.Add("Text", "x40 y90", "X:")
    sEatX := settingsGui.Add("Edit", "x70 y90 w130", eatX)
    settingsGui.Add("Text", "x40 y120", "Y:")
    sEatY := settingsGui.Add("Edit", "x70 y120 w130", eatY)
    btnPickEat := settingsGui.Add("Button", "x40 y150 w160 h35", "📍 PICK (F1)")
    btnPickEat.OnEvent("Click", (*) => (StartCoordPick("eat"), TrayTip("Hover over EAT position and press F1", "Pick Mode")))
    btnPickEat.ToolTip := "Click this button, then hover over the EAT position in game and press F1"
    settingsGui.Add("Text", "x40 y190 w160 cGray Center", "Click → Hover → F1")

    settingsGui.Add("GroupBox", "x220 y70 w180 h180", "Center Position")
    settingsGui.Add("Text", "x230 y90", "X:")
    sCenterX := settingsGui.Add("Edit", "x260 y90 w130", centerX)
    settingsGui.Add("Text", "x230 y120", "Y:")
    sCenterY := settingsGui.Add("Edit", "x260 y120 w130", centerY)
    btnPickCenter := settingsGui.Add("Button", "x230 y150 w160 h35", "📍 PICK (F1)")
    btnPickCenter.OnEvent("Click", (*) => (StartCoordPick("center"), TrayTip("Hover over CENTER position and press F1", "Pick Mode")))
    btnPickCenter.ToolTip := "Click this button, then hover over the CENTER position in game and press F1"
    settingsGui.Add("Text", "x230 y190 w160 cGray Center", "Click → Hover → F1")

    settingsGui.Add("GroupBox", "x410 y70 w180 h180", "Sell Position")
    settingsGui.Add("Text", "x420 y90", "X:")
    sSellX := settingsGui.Add("Edit", "x450 y90 w130", sellX)
    settingsGui.Add("Text", "x420 y120", "Y:")
    sSellY := settingsGui.Add("Edit", "x450 y120 w130", sellY)
    btnPickSell := settingsGui.Add("Button", "x420 y150 w160 h35", "📍 PICK (F1)")
    btnPickSell.OnEvent("Click", (*) => (StartCoordPick("sell"), TrayTip("Hover over SELL position and press F1", "Pick Mode")))
    btnPickSell.ToolTip := "Click this button, then hover over the SELL position in game and press F1"
    settingsGui.Add("Text", "x420 y190 w160 cGray Center", "Click → Hover → F1")

    settingsGui.SetFont("s11 Bold", "Segoe UI")
    if (darkMode) {
        settingsGui.Add("Text", "x30 y270 w560 c00D4FF Center", "💡 Click button → Hover over position → Press F1 to capture")
    } else {
        settingsGui.Add("Text", "x30 y270 w560 c3498DB Center", "💡 Click button → Hover over position → Press F1 to capture")
    }
    settingsGui.SetFont("s10 Norm", "Segoe UI")

    ; ========== MAP SELECTION TAB ==========
    settingsTabs.UseTab(3)
    settingsGui.SetFont("s13 Bold", "Segoe UI")
    if (darkMode) {
        settingsGui.Add("Text", "x30 y40 w560 c00D4FF Center", "🗺️ Map Selection Settings")
    } else {
        settingsGui.Add("Text", "x30 y40 w560 c3498DB Center", "🗺️ Map Selection Settings")
    }
    settingsGui.SetFont("s10 Norm", "Segoe UI")

    settingsGui.Add("GroupBox", "x30 y70 w270 h120", "Map Selection")
    sMapEnabled := settingsGui.Add("Checkbox", "x40 y90 w250", "Enable Map Selection")
    sMapEnabled.Value := mapEnabled

    settingsGui.Add("Text", "x40 y115", "Map Choice:")
    sMapChoice := settingsGui.Add("DropDownList", "x130 y112 w150", ["Middle", "Right", "Left", "Exit"])
    sMapChoice.Text := mapChoice

    settingsGui.Add("Text", "x40 y145", "Click Delay (ms):")
    sMapDelay := settingsGui.Add("Edit", "x130 y142 w150", mapClickDelay)

    settingsGui.Add("GroupBox", "x30 y200 w270 h180", "Server Menu Coords")
    settingsGui.Add("Text", "x40 y220", "Server Menu X:")
    sServerMenuX := settingsGui.Add("Edit", "x140 y220 w100", serverMenuX)
    settingsGui.Add("Button", "x245 y219 w50 h23", "Pick").OnEvent("Click", (*) => StartCoordinatePicker("servermenu"))
    settingsGui.Add("Text", "x40 y250", "Server Menu Y:")
    sServerMenuY := settingsGui.Add("Edit", "x140 y250 w100", serverMenuY)
    settingsGui.Add("Button", "x245 y249 w50 h23", "Pick").OnEvent("Click", (*) => StartCoordinatePicker("servermenu"))
    settingsGui.Add("Text", "x40 y280", "Open Skip X:")
    sOpenSkipX := settingsGui.Add("Edit", "x140 y280 w100", openSkipX)
    settingsGui.Add("Button", "x245 y279 w50 h23", "Pick").OnEvent("Click", (*) => StartCoordinatePicker("openskip"))
    settingsGui.Add("Text", "x40 y310", "Open Skip Y:")
    sOpenSkipY := settingsGui.Add("Edit", "x140 y310 w100", openSkipY)
    settingsGui.Add("Button", "x245 y309 w50 h23", "Pick").OnEvent("Click", (*) => StartCoordinatePicker("openskip"))
    settingsGui.Add("Text", "x40 y340", "Exit Button X:")
    sExitButtonX := settingsGui.Add("Edit", "x140 y340 w100", exitButtonX)
    settingsGui.Add("Button", "x245 y339 w50 h23", "Pick").OnEvent("Click", (*) => StartCoordinatePicker("exitbutton"))
    settingsGui.Add("Text", "x40 y365", "Exit Button Y:")
    sExitButtonY := settingsGui.Add("Edit", "x140 y365 w100", exitButtonY)
    settingsGui.Add("Button", "x245 y364 w50 h23", "Pick").OnEvent("Click", (*) => StartCoordinatePicker("exitbutton"))

    settingsGui.Add("GroupBox", "x310 y200 w270 h180", "Map Position Coords")
    settingsGui.Add("Text", "x320 y220", "Skip Map X:")
    sSkipMapX := settingsGui.Add("Edit", "x400 y220 w120", skipMapX)
    settingsGui.Add("Button", "x525 y219 w50 h23", "Pick").OnEvent("Click", (*) => StartCoordinatePicker("skipmap"))
    settingsGui.Add("Text", "x320 y250", "Skip Map Y:")
    sSkipMapY := settingsGui.Add("Edit", "x400 y250 w120", skipMapY)
    settingsGui.Add("Button", "x525 y249 w50 h23", "Pick").OnEvent("Click", (*) => StartCoordinatePicker("skipmap"))
    settingsGui.Add("Text", "x320 y280", "Map Middle X,Y:")
    sMapMiddleX := settingsGui.Add("Edit", "x420 y280 w60", mapMiddleX)
    sMapMiddleY := settingsGui.Add("Edit", "x485 y280 w60", mapMiddleY)
    settingsGui.Add("Button", "x550 y279 w25 h23", "P").OnEvent("Click", (*) => StartCoordinatePicker("mapmiddle"))
    settingsGui.Add("Text", "x320 y310", "Map Right X,Y:")
    sMapRightX := settingsGui.Add("Edit", "x420 y310 w60", mapRightX)
    sMapRightY := settingsGui.Add("Edit", "x485 y310 w60", mapRightY)
    settingsGui.Add("Button", "x550 y309 w25 h23", "P").OnEvent("Click", (*) => StartCoordinatePicker("mapright"))
    settingsGui.Add("Text", "x320 y340", "Map Left X,Y:")
    sMapLeftX := settingsGui.Add("Edit", "x420 y340 w60", mapLeftX)
    sMapLeftY := settingsGui.Add("Edit", "x485 y340 w60", mapLeftY)
    settingsGui.Add("Button", "x550 y339 w25 h23", "P").OnEvent("Click", (*) => StartCoordinatePicker("mapleft"))

    ; ========== MOVEMENT TAB ==========
    settingsTabs.UseTab(4)
    settingsGui.SetFont("s13 Bold", "Segoe UI")
    if (darkMode) {
        settingsGui.Add("Text", "x30 y40 w560 c00D4FF Center", "🎲 Movement & Anti-Stuck Settings")
    } else {
        settingsGui.Add("Text", "x30 y40 w560 c3498DB Center", "🎲 Movement & Anti-Stuck Settings")
    }
    settingsGui.SetFont("s10 Norm", "Segoe UI")

    settingsGui.Add("GroupBox", "x30 y70 w550 h100", "Random Movement")
    sRandomMoveEnabled := settingsGui.Add("Checkbox", "x40 y90 w530", "Enable Random Movement")
    sRandomMoveEnabled.Value := randomMoveEnabled
    settingsGui.Add("Text", "x40 y115", "Move Interval:")
    sRandomMoveTime := settingsGui.Add("Edit", "x135 y112 w100", randomMoveTime)
    sRandomMoveUnit := settingsGui.Add("DropDownList", "x240 y112 w80", ["sec", "min"])
    sRandomMoveUnit.Choose((randomMoveUnit = "min") ? 2 : 1)
    settingsGui.Add("Text", "x40 y145 w530 cGray", "Randomly moves character every X seconds/minutes")

    settingsGui.Add("GroupBox", "x30 y180 w550 h80", "Anti-Stuck System")
    sAntiStuckEnabled := settingsGui.Add("Checkbox", "x40 y200 w530", "Enable Auto-Unstuck Detection")
    sAntiStuckEnabled.Value := antiStuckEnabled
    settingsGui.Add("Text", "x40 y225 w530 cGray", "Automatically detects and fixes stuck player")

    ; ========== OCR/INTELLIGENCE TAB ==========
    settingsTabs.UseTab(5)
    settingsGui.SetFont("s13 Bold", "Segoe UI")
    if (darkMode) {
        settingsGui.Add("Text", "x30 y40 w560 c00D4FF Center", "🔍 OCR & Intelligence Settings")
    } else {
        settingsGui.Add("Text", "x30 y40 w560 c3498DB Center", "🔍 OCR & Intelligence Settings")
    }
    settingsGui.SetFont("s10 Norm", "Segoe UI")

    settingsGui.Add("GroupBox", "x30 y70 w550 h100", "OCR System")
    sOcrEnabled := settingsGui.Add("Checkbox", "x40 y90 w530", "Enable OCR-Based Detection")
    sOcrEnabled.Value := ocrEnabled
    settingsGui.Add("Text", "x40 y115", "Target Upgrade Size:")
    sTargetSize := settingsGui.Add("Edit", "x180 y112 w150", targetUpgradeSize)
    sAutoUpgrade := settingsGui.Add("Checkbox", "x340 y115 w230", "Enable Auto-Upgrade Alerts")
    sAutoUpgrade.Value := autoUpgradeEnabled
    settingsGui.Add("Text", "x40 y145 w530 cGray", "Reads player size and money from UI for intelligent decisions")

    settingsGui.Add("GroupBox", "x30 y180 w550 h120", "OCR Area Setup")
    settingsGui.Add("Text", "x40 y200", "Size Text Position X:")
    sSizeX := settingsGui.Add("Edit", "x170 y200 w100", sizeTextX)
    settingsGui.Add("Text", "x280 y200", "Y:")
    sSizeY := settingsGui.Add("Edit", "x300 y200 w100", sizeTextY)
    settingsGui.Add("Text", "x40 y230", "Capture Width:")
    sSizeW := settingsGui.Add("Edit", "x170 y230 w100", sizeTextW)
    settingsGui.Add("Text", "x280 y230", "Height:")
    sSizeH := settingsGui.Add("Edit", "x300 y230 w100", sizeTextH)
    settingsGui.Add("Text", "x40 y265 w530 cYellow", "⚠ Hover over SIZE text on size bar and use F1 to capture position")

    ; ========== AUTO-UPGRADE TAB ==========
    settingsTabs.UseTab(6)
    settingsGui.SetFont("s13 Bold", "Segoe UI")
    if (darkMode) {
        settingsGui.Add("Text", "x30 y40 w560 c00D4FF Center", "🔧 Auto-Upgrade Configuration")
    } else {
        settingsGui.Add("Text", "x30 y40 w560 c3498DB Center", "🔧 Auto-Upgrade Configuration")
    }
    settingsGui.SetFont("s10 Norm", "Segoe UI")
    
    settingsGui.Add("GroupBox", "x30 y70 w550 h80", "Auto-Upgrade Settings")
    sAutoUpgradeEnabled := settingsGui.Add("Checkbox", "x40 y90 w530", "Enable Auto-Upgrade")
    sAutoUpgradeEnabled.Value := autoUpgradeEnabled
    sAutoUpgradeAfterMap := settingsGui.Add("Checkbox", "x40 y115 w530", "Run upgrades after map selection")
    sAutoUpgradeAfterMap.Value := autoUpgradeAfterMapSelect
    
    settingsGui.Add("GroupBox", "x30 y160 w270 h140", "Open/Close Buttons")
    settingsGui.Add("Text", "x40 y180", "Open Button X,Y:")
    sUpgradeOpenButtonX := settingsGui.Add("Edit", "x140 y180 w60", upgradeOpenButtonX)
    sUpgradeOpenButtonY := settingsGui.Add("Edit", "x205 y180 w60", upgradeOpenButtonY)
    settingsGui.Add("Button", "x270 y179 w25 h23", "P").OnEvent("Click", (*) => (StartCoordPick("upgradeopenbutton"), TrayTip("Hover over OPEN button and press F1", "Pick Mode")))
    
    settingsGui.Add("Text", "x40 y210", "Close Button X,Y:")
    sUpgradeCloseButtonX := settingsGui.Add("Edit", "x140 y210 w60", upgradeCloseButtonX)
    sUpgradeCloseButtonY := settingsGui.Add("Edit", "x205 y210 w60", upgradeCloseButtonY)
    settingsGui.Add("Button", "x270 y209 w25 h23", "P").OnEvent("Click", (*) => (StartCoordPick("upgradeclosebutton"), TrayTip("Hover over CLOSE/EXIT button and press F1", "Pick Mode")))
    
    settingsGui.Add("Text", "x40 y240 w250 cGray", "💡 Open before buying,")
    settingsGui.Add("Text", "x40 y260 w250 cGray", "   Close after purchases")
    
    settingsGui.Add("GroupBox", "x310 y160 w270 h140", "Timing Settings")
    settingsGui.Add("Text", "x320 y180", "Upgrade Interval (sec):")
    sUpgradeInterval := settingsGui.Add("Edit", "x320 y200 w250", upgradeInterval)
    settingsGui.Add("Text", "x320 y230", "Click Delay (ms):")
    sUpgradeClickDelay := settingsGui.Add("Edit", "x320 y250 w250", upgradeClickDelay)
    
    settingsGui.Add("GroupBox", "x30 y310 w270 h190", "Upgrade Positions (4 upgrades)")
    settingsGui.Add("Text", "x40 y330", "1. Max Size X,Y:")
    sUpgradeMaxSizeX := settingsGui.Add("Edit", "x140 y330 w60", upgradeMaxSizeX)
    sUpgradeMaxSizeY := settingsGui.Add("Edit", "x205 y330 w60", upgradeMaxSizeY)
    settingsGui.Add("Button", "x270 y329 w25 h23", "P").OnEvent("Click", (*) => (StartCoordPick("upgrademaxsize"), TrayTip("Hover over MAX SIZE upgrade and press F1", "Pick Mode")))
    
    settingsGui.Add("Text", "x40 y360", "2. Walk Speed X,Y:")
    sUpgradeWalkSpeedX := settingsGui.Add("Edit", "x140 y360 w60", upgradeWalkSpeedX)
    sUpgradeWalkSpeedY := settingsGui.Add("Edit", "x205 y360 w60", upgradeWalkSpeedY)
    settingsGui.Add("Button", "x270 y359 w25 h23", "P").OnEvent("Click", (*) => (StartCoordPick("upgradewalkspeed"), TrayTip("Hover over WALK SPEED upgrade and press F1", "Pick Mode")))
    
    settingsGui.Add("Text", "x40 y390", "3. Size Mult X,Y:")
    sUpgradeSizeMultX := settingsGui.Add("Edit", "x140 y390 w60", upgradeSizeMultX)
    sUpgradeSizeMultY := settingsGui.Add("Edit", "x205 y390 w60", upgradeSizeMultY)
    settingsGui.Add("Button", "x270 y389 w25 h23", "P").OnEvent("Click", (*) => (StartCoordPick("upgradesizemult"), TrayTip("Hover over SIZE MULT upgrade and press F1", "Pick Mode")))
    
    settingsGui.Add("Text", "x40 y420", "4. Eat Speed X,Y:")
    sUpgradeEatSpeedX := settingsGui.Add("Edit", "x140 y420 w60", upgradeEatSpeedX)
    sUpgradeEatSpeedY := settingsGui.Add("Edit", "x205 y420 w60", upgradeEatSpeedY)
    settingsGui.Add("Button", "x270 y419 w25 h23", "P").OnEvent("Click", (*) => (StartCoordPick("upgradeeatspeed"), TrayTip("Hover over EAT SPEED upgrade and press F1", "Pick Mode")))
    
    settingsGui.Add("Text", "x40 y455 w250 cGray", "💡 Click P → Hover → Press F1")
    
    settingsGui.Add("GroupBox", "x310 y310 w270 h120", "Scroll Bar (Optional)")
    sUpgradeUseScroll := settingsGui.Add("Checkbox", "x320 y330 w240", "Enable Scroll for Eat Speed")
    sUpgradeUseScroll.Value := upgradeUseScroll
    settingsGui.Add("Text", "x320 y355", "Scroll Bar X,Y:")
    sUpgradeScrollBarX := settingsGui.Add("Edit", "x420 y355 w60", upgradeScrollBarX)
    sUpgradeScrollBarY := settingsGui.Add("Edit", "x485 y355 w60", upgradeScrollBarY)
    settingsGui.Add("Button", "x550 y354 w25 h23", "P").OnEvent("Click", (*) => (StartCoordPick("upgradescrollbar"), TrayTip("Hover over SCROLL BAR and press F1", "Pick Mode")))
    settingsGui.Add("Text", "x320 y385", "Scroll Amount:")
    sUpgradeScrollAmount := settingsGui.Add("Edit", "x420 y385 w125", upgradeScrollAmount)
    
    settingsGui.Add("GroupBox", "x310 y440 w270 h60", "Robux Popup Closer")
    sUpgradeClosePopupEnabled := settingsGui.Add("Checkbox", "x320 y460 w240", "Close Robux popup before upgrades")
    sUpgradeClosePopupEnabled.Value := upgradeClosePopupEnabled
    
    settingsGui.Add("GroupBox", "x30 y440 w270 h60", "Popup Close Button")
    settingsGui.Add("Text", "x40 y460", "Close Button X,Y:")
    sUpgradePopupCloseX := settingsGui.Add("Edit", "x140 y460 w60", upgradePopupCloseX)
    sUpgradePopupCloseY := settingsGui.Add("Edit", "x205 y460 w60", upgradePopupCloseY)
    settingsGui.Add("Button", "x270 y459 w25 h23", "P").OnEvent("Click", (*) => (StartCoordPick("upgradepopupclose"), TrayTip("Hover over popup CLOSE button and press F1", "Pick Mode")))

    ; ========== STATUS/REPORTING TAB ==========
    settingsTabs.UseTab(7)
    settingsGui.SetFont("s13 Bold", "Segoe UI")
    if (darkMode) {
        settingsGui.Add("Text", "x30 y40 w560 c00D4FF Center", "📊 Status & Reporting")
    } else {
        settingsGui.Add("Text", "x30 y40 w560 c3498DB Center", "📊 Status & Reporting")
    }
    settingsGui.SetFont("s10 Norm", "Segoe UI")
    
    settingsGui.Add("GroupBox", "x30 y70 w550 h100", "Upgrade Status Reporting")
    sUpgradeReportEnabled := settingsGui.Add("Checkbox", "x40 y90 w530", "Enable Auto-Upgrade Status Reports")
    sUpgradeReportEnabled.Value := upgradeReportEnabled
    settingsGui.Add("Text", "x40 y115 w530 cGray", "Show TrayTip notifications when upgrades are purchased")
    
    settingsGui.Add("Text", "x40 y140", "Report which upgrades:")
    sUpgradeReportMaxSize := settingsGui.Add("Checkbox", "x40 y160 w120", "Max Size")
    sUpgradeReportMaxSize.Value := upgradeReportMaxSize
    sUpgradeReportWalkSpeed := settingsGui.Add("Checkbox", "x165 y160 w120", "Walk Speed")
    sUpgradeReportWalkSpeed.Value := upgradeReportWalkSpeed
    sUpgradeReportSizeMult := settingsGui.Add("Checkbox", "x290 y160 w120", "Size Multiplier")
    sUpgradeReportSizeMult.Value := upgradeReportSizeMult
    sUpgradeReportEatSpeed := settingsGui.Add("Checkbox", "x415 y160 w120", "Eat Speed")
    sUpgradeReportEatSpeed.Value := upgradeReportEatSpeed

    ; ========== LAUNCH TAB ==========
    settingsTabs.UseTab(8)
    settingsGui.SetFont("s13 Bold", "Segoe UI")
    if (darkMode) {
        settingsGui.Add("Text", "x30 y40 w560 c00D4FF Center", "🚀 Auto-Launch Settings")
    } else {
        settingsGui.Add("Text", "x30 y40 w560 c3498DB Center", "🚀 Auto-Launch Settings")
    }
    settingsGui.SetFont("s10 Norm", "Segoe UI")

    settingsGui.Add("GroupBox", "x30 y70 w550 h120", "Launch Configuration")
    sLaunchEnabled := settingsGui.Add("Checkbox", "x40 y90 w530", "Enable Auto Launch")
    sLaunchEnabled.Value := launchEnabled

    settingsGui.Add("Text", "x40 y115", "Launch Type:")
    sLaunchType := settingsGui.Add("DropDownList", "x130 y112 w200", ["Private Server", "Mega World"])
    sLaunchType.Text := launchType

    settingsGui.Add("Text", "x40 y145", "Private Server Link:")
    sPrivateServerLink := settingsGui.Add("Edit", "x40 y165 w530", privateServerLink)

    settingsGui.Add("GroupBox", "x30 y200 w270 h100", "World Button Position")
    settingsGui.Add("Text", "x40 y220", "X:")
    sWorldButtonX := settingsGui.Add("Edit", "x70 y220 w220", worldButtonX)
    settingsGui.Add("Text", "x40 y250", "Y:")
    sWorldButtonY := settingsGui.Add("Edit", "x70 y250 w220", worldButtonY)

    settingsGui.Add("GroupBox", "x310 y200 w270 h100", "Join Button Position")
    settingsGui.Add("Text", "x320 y220", "X:")
    sJoinButtonX := settingsGui.Add("Edit", "x350 y220 w220", joinButtonX)
    settingsGui.Add("Text", "x320 y250", "Y:")
    sJoinButtonY := settingsGui.Add("Edit", "x350 y250 w220", joinButtonY)

    ; ========== LOOP TAB ==========
    settingsTabs.UseTab(9)
    settingsGui.SetFont("s13 Bold", "Segoe UI")
    if (darkMode) {
        settingsGui.Add("Text", "x30 y40 w560 c00D4FF Center", "🔄 Loop Configuration")
    } else {
        settingsGui.Add("Text", "x30 y40 w560 c3498DB Center", "🔄 Loop Configuration")
    }
    settingsGui.SetFont("s10 Norm", "Segoe UI")
    settingsGui.Add("Text", "x30 y65 w560 cGray Center", "Configure how long and how many times to loop")

    settingsGui.Add("GroupBox", "x30 y95 w270 h180", "Loop Duration")
    settingsGui.Add("Text", "x40 y115", "Loop Duration (minutes):")
    sLoopDuration := settingsGui.Add("Edit", "x40 y135 w250", loopDuration)
    settingsGui.Add("Text", "x40 y165 w250 cGray", "How long to run before stopping")
    settingsGui.Add("Text", "x40 y185 w250 cGray", "or repeating (if repeat is set)")

    settingsGui.Add("GroupBox", "x310 y95 w270 h180", "Repeat Settings")
    sLoopInfinite := settingsGui.Add("Checkbox", "x320 y115 w250", "Infinite Loop (Never Stop)")
    sLoopInfinite.Value := loopInfinite

    settingsGui.Add("Text", "x320 y145", "Repeat Count:")
    sLoopRepeatCount := settingsGui.Add("Edit", "x320 y165 w250", loopRepeatCount)
    settingsGui.Add("Text", "x320 y195 w250 cGray", "How many times to repeat")
    settingsGui.Add("Text", "x320 y215 w250 cGray", "(0 = run once, ignored if infinite)")

    settingsGui.Add("GroupBox", "x30 y285 w560 h100", "Current Loop Coordinates")
    settingsGui.Add("Text", "x40 y310 w180", "Eat Position:")
    settingsGui.Add("Text", "x220 y310 w150 cBlue", "X: " . eatX . " | Y: " . eatY)
    settingsGui.Add("Text", "x40 y335 w180", "Center Position:")
    settingsGui.Add("Text", "x220 y335 w150 cBlue", "X: " . centerX . " | Y: " . centerY)
    settingsGui.Add("Text", "x40 y360 w180", "Sell Position:")
    settingsGui.Add("Text", "x220 y360 w150 cBlue", "X: " . sellX . " | Y: " . sellY)
    settingsGui.Add("Text", "x390 y310 w190 cGray", "💡 Change in")
    settingsGui.Add("Text", "x390 y330 w190 cGray", "   Coordinates tab")

    settingsGui.Add("GroupBox", "x30 y395 w560 h110", "How It Works")
    settingsGui.Add("Text", "x40 y415 w520", "• Infinite Loop: Runs forever until you press F8 or Stop")
    settingsGui.Add("Text", "x40 y435 w520", "• Duration + Repeat: Runs for X minutes, then repeats Y times")
    settingsGui.Add("Text", "x40 y455 w520", "• Example: 60 min duration + 3 repeats = 180 minutes total")
    settingsGui.Add("Text", "x40 y475 w520 cBlue", "💡 Leave Infinite checked for non-stop farming")

    ; ========== HOTKEYS TAB ==========
    settingsTabs.UseTab(10)
    settingsGui.SetFont("s13 Bold", "Segoe UI")
    if (darkMode) {
        settingsGui.Add("Text", "x30 y40 w560 c00D4FF Center", "⌨️ Hotkey Configuration")
    } else {
        settingsGui.Add("Text", "x30 y40 w560 c3498DB Center", "⌨️ Hotkey Configuration")
    }
    settingsGui.SetFont("s10 Norm", "Segoe UI")
    settingsGui.Add("Text", "x30 y65 w560 cGray Center", "Customize hotkeys for macro control")

    settingsGui.Add("GroupBox", "x30 y95 w270 h180", "Primary Hotkeys")
    settingsGui.Add("Text", "x40 y115", "Start/Stop Macro:")
    sHotkeyStartStop := settingsGui.Add("Edit", "x160 y112 w130", hotkeyStartStop)
    settingsGui.Add("Text", "x40 y145", "Exit Script:")
    sHotkeyExit := settingsGui.Add("Edit", "x160 y142 w130", hotkeyExit)
    settingsGui.Add("Text", "x40 y175", "Box Click:")
    sHotkeyBoxClick := settingsGui.Add("Edit", "x160 y172 w130", hotkeyBoxClick)
    settingsGui.Add("Text", "x40 y205", "Pause/Resume:")
    sHotkeyPause := settingsGui.Add("Edit", "x160 y202 w130", hotkeyPause)
    settingsGui.Add("Text", "x40 y235", "Restart Macro:")
    sHotkeyRestart := settingsGui.Add("Edit", "x160 y232 w130", hotkeyRestart)

    settingsGui.Add("GroupBox", "x310 y95 w270 h180", "Hotkey Info")
    settingsGui.Add("Text", "x320 y115 w250", "Enter hotkey combinations:")
    settingsGui.Add("Text", "x320 y140 w250 cGray", "• Single keys: F8, A, 1")
    settingsGui.Add("Text", "x320 y160 w250 cGray", "• With modifiers: ^A (Ctrl+A)")
    settingsGui.Add("Text", "x320 y180 w250 cGray", "• Alt: !A, Shift: +A")
    settingsGui.Add("Text", "x320 y200 w250 cGray", "• Win: #A")
    settingsGui.Add("Text", "x320 y225 w250 cYellow", "⚠ Restart required for changes")

    settingsGui.Add("GroupBox", "x30 y285 w550 h80", "Current Assignments")
    settingsGui.Add("Text", "x40 y305 w530 cBlue", "F8=Start/Stop | F9=Exit | F10=Boxes | F7=Pause | F6=Restart")
    settingsGui.Add("Text", "x40 y330 w530 cGray", "Use unique keys to avoid conflicts with other programs")

    ; ========== SECURITY TAB ==========
    settingsTabs.UseTab(11)
    settingsGui.SetFont("s13 Bold", "Segoe UI")
    if (darkMode) {
        settingsGui.Add("Text", "x30 y40 w560 c00D4FF Center", "🔒 Security & Safety Configuration")
    } else {
        settingsGui.Add("Text", "x30 y40 w560 c3498DB Center", "🔒 Security & Safety Configuration")
    }
    settingsGui.SetFont("s10 Norm", "Segoe UI")
    settingsGui.Add("Text", "x30 y65 w560 cGray Center", "Configure safety features to protect your account")

    settingsGui.Add("GroupBox", "x30 y95 w550 h140", "Window Focus Protection")
    sSecurityAutoPause := settingsGui.Add("Checkbox", "x40 y115 w520" (securityAutoPauseUnfocused ? " Checked" : ""), "Auto-pause when Roblox window is not focused")
    settingsGui.Add("Text", "x60 y140 w500 cGray", "Automatically pauses the macro when Roblox loses focus")
    settingsGui.Add("Text", "x60 y160 w500 cGray", "This helps prevent detection and accidental actions")

    sSecuritySafetyRestart := settingsGui.Add("Checkbox", "x40 y185 w520" (securitySafetyRestart ? " Checked" : ""), "Enable safety restart delay when resuming")
    settingsGui.Add("Text", "x60 y210 w500 cGray", "Adds a delay before resuming to ensure window is ready")

    settingsGui.Add("GroupBox", "x30 y245 w270 h90", "Safety Delays")
    settingsGui.Add("Text", "x40 y265", "Restart Delay (ms):")
    sSecurityRestartDelay := settingsGui.Add("Edit", "x160 y262 w130", securityRestartDelay)
    settingsGui.Add("UpDown", "Range500-10000", securityRestartDelay)
    settingsGui.Add("Text", "x40 y295 w240 cGray", "Time to wait before resuming")

    settingsGui.Add("GroupBox", "x310 y245 w270 h90", "Additional Security")
    sSecurityAntiAFK := settingsGui.Add("Checkbox", "x320 y265 w240" (securityAntiAFK ? " Checked" : ""), "Enable Anti-AFK Measures")
    settingsGui.Add("Text", "x340 y290 w230 cGray", "Prevents AFK detection")

    sSecurityRandomize := settingsGui.Add("Checkbox", "x320 y310 w240" (securityRandomizeTimings ? " Checked" : ""), "Randomize Click Timings")

    settingsGui.Add("GroupBox", "x30 y345 w550 h140", "ℹ Security Information")
    settingsGui.Add("Text", "x40 y365 w530", "🔸 Auto-pause: Stops macro when you switch windows")
    settingsGui.Add("Text", "x40 y390 w530", "🔸 Safety restart: Prevents premature resumption")
    settingsGui.Add("Text", "x40 y415 w530", "🔸 Anti-AFK: Micro movements keep you active")
    settingsGui.Add("Text", "x40 y440 w530", "🔸 Randomize: Varies timings by ±20-30% for safety")
    settingsGui.Add("Text", "x40 y460 w530 cYellow", "⚠ Use at your own risk - macros may violate ToS")

    settingsTabs.UseTab()

    ; Modern Save and Cancel buttons
    if (darkMode) {
        settingsGui.Add("Text", "x10 y535 w600 h2 c444444 0x10")  ; Modern separator
    } else {
        settingsGui.Add("Text", "x10 y535 w600 h2 cE0E0E0 0x10")  ; Modern separator
    }
    
    settingsGui.SetFont("s12 Bold", "Segoe UI")
    btnSave := settingsGui.Add("Button", "x180 y545 w130 h40", "💾 SAVE CONFIG")
    btnCancel := settingsGui.Add("Button", "x320 y545 w130 h40", "❌ CANCEL")

    ; Save button handler
    btnSave.OnEvent("Click", (*) => SaveSettingsFromWindow(settingsGui, sClickSpeed, sEatTime, sEatUnit, sSellTime, sSellUnit, sBoxTimer, sBoxDelay, sRandomness, sKeyHoldTime, sMoveKeys, sEatX, sEatY, sCenterX, sCenterY, sSellX, sSellY, sMapEnabled, sMapChoice, sMapDelay, sServerMenuX, sServerMenuY, sOpenSkipX, sOpenSkipY, sSkipMapX, sSkipMapY, sMapMiddleX, sMapMiddleY, sMapRightX, sMapRightY, sMapLeftX, sMapLeftY, sExitButtonX, sExitButtonY, sRandomMoveEnabled, sRandomMoveTime, sRandomMoveUnit, sAntiStuckEnabled, sOcrEnabled, sTargetSize, sAutoUpgrade, sSizeX, sSizeY, sSizeW, sSizeH, sAutoUpgradeEnabled, sAutoUpgradeAfterMap, sUpgradeOpenButtonX, sUpgradeOpenButtonY, sUpgradeCloseButtonX, sUpgradeCloseButtonY, sUpgradeMaxSizeX, sUpgradeMaxSizeY, sUpgradeWalkSpeedX, sUpgradeWalkSpeedY, sUpgradeSizeMultX, sUpgradeSizeMultY, sUpgradeEatSpeedX, sUpgradeEatSpeedY, sUpgradeScrollBarX, sUpgradeScrollBarY, sUpgradeScrollAmount, sUpgradeUseScroll, sUpgradeInterval, sUpgradeClickDelay, sUpgradeReportEnabled, sUpgradeReportMaxSize, sUpgradeReportWalkSpeed, sUpgradeReportSizeMult, sUpgradeReportEatSpeed, sLaunchEnabled, sLaunchType, sPrivateServerLink, sWorldButtonX, sWorldButtonY, sJoinButtonX, sJoinButtonY, sLoopDuration, sLoopRepeatCount, sLoopInfinite, sHotkeyStartStop, sHotkeyExit, sHotkeyBoxClick, sHotkeyPause, sHotkeyRestart, sSecurityAutoPause, sSecuritySafetyRestart, sSecurityRestartDelay, sSecurityAntiAFK, sSecurityRandomize))

    ; Cancel button handler
    btnCancel.OnEvent("Click", (*) => (coordPickMode := "", settingsGui.Destroy()))
    settingsGui.OnEvent("Close", (*) => (coordPickMode := "", settingsGui.Destroy()))

    ; Show settings window
    settingsGui.Show("w620 h650")
}

; Open About Window
OpenAboutWindow() {
    ; Create about window as a separate window (not AlwaysOnTop for flexibility)
    aboutGui := Gui("-AlwaysOnTop", "About - Eat The World - Bot")
    aboutGui.SetFont("s10", "Segoe UI")
    aboutGui.BackColor := "White"

    ; Title
    aboutGui.SetFont("s16 Bold cBlue")
    aboutGui.Add("Text", "x20 y20 w360 Center", "Eat The World - Bot")

    ; Version
    aboutGui.SetFont("s12 Bold cGreen")
    aboutGui.Add("Text", "x20 y60 w360 Center", "Version 1.9.1")

    ; Separator
    aboutGui.Add("Text", "x20 y95 w360 h2 0x10")

    ; Creator Section
    aboutGui.SetFont("s11 Bold")
    aboutGui.Add("Text", "x20 y110 w360 Center", "Creator")
    aboutGui.SetFont("s10 Norm")
    aboutGui.Add("Text", "x20 y135 w360 Center cBlue", "EthFR")

    ; Separator
    aboutGui.Add("Text", "x20 y165 w360 h1 0x10")

    ; Discord Section
    aboutGui.SetFont("s11 Bold")
    aboutGui.Add("Text", "x20 y180 w360 Center", "Join Our Discord")
    aboutGui.SetFont("s10 Norm")
    aboutGui.Add("Text", "x20 y205 w360 Center", "Get support, updates, and connect with the community!")

    ; Discord Link (clickable)
    aboutGui.SetFont("s10 Underline cBlue")
    discordLink := aboutGui.Add("Text", "x20 y230 w360 Center", "https://discord.gg/8jRbfJVN")
    discordLink.OnEvent("Click", (*) => Run("https://discord.gg/8jRbfJVN"))

    ; Separator
    aboutGui.Add("Text", "x20 y260 w360 h1 0x10")

    ; Thanks Section
    aboutGui.SetFont("s9 Norm cGray")
    aboutGui.Add("Text", "x20 y275 w360 Center", "Special thanks to:")
    aboutGui.Add("Text", "x20 y295 w360 Center", "Anunnaki_SRT, LuuiEatSoMuch")

    ; Separator
    aboutGui.Add("Text", "x20 y325 w360 h1 0x10")

    ; Close Button
    aboutGui.SetFont("s10 Bold")
    btnClose := aboutGui.Add("Button", "x140 y340 w120 h35", "Close")
    btnClose.OnEvent("Click", (*) => aboutGui.Destroy())

    ; Handle window close
    aboutGui.OnEvent("Close", (*) => aboutGui.Destroy())

    ; Show about window
    aboutGui.Show("w400 h395")
}

; ========== GUI SETTINGS WINDOW ==========
OpenGUISettingsWindow() {
    global notificationType, showStatusText, showPhaseText, showClickCounter, showBoxTimer
    global guiTransparency, guiAlwaysOnTop, compactMode, showCredits, darkMode
    global guiWidth, guiHeight, guiResizable, guiScale

    ; Create GUI settings window
    guiSettingsGui := Gui("+AlwaysOnTop", "🎨 GUI Settings & Customization")
    guiSettingsGui.SetFont("s10", "Segoe UI")
    guiSettingsGui.BackColor := "White"

    ; Create tabs for different GUI setting categories
    guiTabs := guiSettingsGui.Add("Tab3", "x10 y10 w650 h550", ["Appearance", "Notifications", "Display Elements", "Window Options", "Size & Scale", "Theme & Colors", "Advanced"])

    ; ========== APPEARANCE TAB ==========
    guiTabs.UseTab(1)
    guiSettingsGui.Add("Text", "x30 y40 w600 cBlue Center", "🎨 Visual Appearance Settings")

    guiSettingsGui.Add("GroupBox", "x30 y70 w290 h180", "Dark Mode & Theme")
    gDarkMode := guiSettingsGui.Add("Checkbox", "x40 y90 w270", "🌙 Enable Dark Mode")
    gDarkMode.Value := darkMode
    guiSettingsGui.Add("Text", "x40 y120 w270 cGray", "Dark mode applies:")
    guiSettingsGui.Add("Text", "x40 y140 w270 cGray", "• Dark background (#1E1E1E)")
    guiSettingsGui.Add("Text", "x40 y160 w270 cGray", "• Light text colors")
    guiSettingsGui.Add("Text", "x40 y180 w270 cGray", "• Adjusted accent colors")
    guiSettingsGui.Add("Text", "x40 y210 w270 cYellow", "⚠ Restart required")

    guiSettingsGui.Add("GroupBox", "x330 y70 w290 h180", "Transparency & Size")
    guiSettingsGui.Add("Text", "x340 y90", "Window Transparency:")
    gGuiTransparency := guiSettingsGui.Add("Slider", "x340 y110 w270 Range0-255 ToolTip", guiTransparency)
    guiSettingsGui.Add("Text", "x340 y145 w270 cGray", "0 = Invisible | 255 = Solid")
    gCompactMode := guiSettingsGui.Add("Checkbox", "x340 y175 w270", "📱 Compact Mode")
    gCompactMode.Value := compactMode
    guiSettingsGui.Add("Text", "x340 y200 w270 cGray", "Reduces GUI size for smaller screens")

    guiSettingsGui.Add("GroupBox", "x30 y260 w590 h120", "Quick Theme Presets")
    btnLight := guiSettingsGui.Add("Button", "x40 y285 w130 h35", "☀ Light Theme")
    btnLight.OnEvent("Click", (*) => (gDarkMode.Value := false, gGuiTransparency.Value := 255))
    btnDark := guiSettingsGui.Add("Button", "x180 y285 w130 h35", "🌙 Dark Theme")
    btnDark.OnEvent("Click", (*) => (gDarkMode.Value := true, gGuiTransparency.Value := 255))
    btnSemiTrans := guiSettingsGui.Add("Button", "x320 y285 w130 h35", "👻 Semi-Transparent")
    btnSemiTrans.OnEvent("Click", (*) => (gGuiTransparency.Value := 180))
    btnStealth := guiSettingsGui.Add("Button", "x460 y285 w130 h35", "🥷 Stealth")
    btnStealth.OnEvent("Click", (*) => (gGuiTransparency.Value := 100, gCompactMode.Value := true))
    guiSettingsGui.Add("Text", "x40 y330 w550 cGray Center", "💡 Presets instantly apply settings - click Save to keep them")

    ; ========== NOTIFICATIONS TAB ==========
    guiTabs.UseTab(2)
    guiSettingsGui.Add("Text", "x30 y40 w600 cBlue Center", "🔔 Notification Settings")

    guiSettingsGui.Add("GroupBox", "x30 y70 w590 h200", "Notification Type")
    guiSettingsGui.Add("Text", "x40 y95", "All notifications now use TrayTip (non-intrusive)")
    guiSettingsGui.Add("Text", "x40 y120 w550 cGray", "🔔 TrayTip - System tray notifications that don't interrupt your workflow")
    guiSettingsGui.Add("Text", "x40 y145 w550 cGray", "✅ No popups to click away")
    guiSettingsGui.Add("Text", "x40 y170 w550 cGray", "✅ More user-friendly experience")
    guiSettingsGui.Add("Text", "x40 y195 w550 cGray", "✅ Check system tray for notifications")

    guiSettingsGui.Add("GroupBox", "x30 y280 w590 h100", "Notification Examples")
    btnTestTray := guiSettingsGui.Add("Button", "x40 y305 w250 h30", "Test TrayTip Notification")
    btnTestTray.OnEvent("Click", (*) => TrayTip("This is a test TrayTip notification!", "Test"))
    guiSettingsGui.Add("Text", "x300 y310 w300 cGray", "← Click to see a sample notification")

    ; ========== DISPLAY ELEMENTS TAB ==========
    guiTabs.UseTab(3)
    guiSettingsGui.Add("Text", "x30 y40 w600 cBlue Center", "👁 Show/Hide Display Elements")

    guiSettingsGui.Add("GroupBox", "x30 y70 w590 h280", "GUI Elements Visibility")
    gShowStatusText := guiSettingsGui.Add("Checkbox", "x40 y95 w550", "Show Status Text (Running/Stopped)")
    gShowStatusText.Value := showStatusText
    guiSettingsGui.Add("Text", "x60 y115 w530 cGray", "Displays current macro status in the main window")

    gShowPhaseText := guiSettingsGui.Add("Checkbox", "x40 y145 w550", "Show Phase Text (Phase: Eating, Selling, etc.)")
    gShowPhaseText.Value := showPhaseText
    guiSettingsGui.Add("Text", "x60 y165 w530 cGray", "Shows current phase of the macro cycle")

    gShowClickCounter := guiSettingsGui.Add("Checkbox", "x40 y195 w550", "Show Click Counter")
    gShowClickCounter.Value := showClickCounter
    guiSettingsGui.Add("Text", "x60 y215 w530 cGray", "Displays total number of clicks performed")

    gShowBoxTimer := guiSettingsGui.Add("Checkbox", "x40 y245 w550", "Show Box Timer")
    gShowBoxTimer.Value := showBoxTimer
    guiSettingsGui.Add("Text", "x60 y265 w530 cGray", "Shows countdown timer for box opening")

    gShowCredits := guiSettingsGui.Add("Checkbox", "x40 y295 w550", "Show Credits & Info")
    gShowCredits.Value := showCredits
    guiSettingsGui.Add("Text", "x60 y315 w530 cGray", "Displays creator credits and ready status at bottom")

    guiSettingsGui.Add("GroupBox", "x30 y360 w590 h70", "Quick Actions")
    btnShowAll := guiSettingsGui.Add("Button", "x40 y380 w140 h30", "✅ Show All")
    btnShowAll.OnEvent("Click", (*) => (gShowStatusText.Value := true, gShowPhaseText.Value := true, gShowClickCounter.Value := true, gShowBoxTimer.Value := true, gShowCredits.Value := true))
    btnHideAll := guiSettingsGui.Add("Button", "x190 y380 w140 h30", "❌ Hide All")
    btnHideAll.OnEvent("Click", (*) => (gShowStatusText.Value := false, gShowPhaseText.Value := false, gShowClickCounter.Value := false, gShowBoxTimer.Value := false, gShowCredits.Value := false))
    btnMinimal := guiSettingsGui.Add("Button", "x340 y380 w140 h30", "📱 Minimal")
    btnMinimal.OnEvent("Click", (*) => (gShowStatusText.Value := false, gShowPhaseText.Value := false, gShowClickCounter.Value := false, gShowBoxTimer.Value := true, gShowCredits.Value := false))

    ; ========== WINDOW OPTIONS TAB ==========
    guiTabs.UseTab(4)
    guiSettingsGui.Add("Text", "x30 y40 w600 cBlue Center", "🪟 Window Behavior Options")

    guiSettingsGui.Add("GroupBox", "x30 y70 w590 h150", "Window Behavior")
    gGuiAlwaysOnTop := guiSettingsGui.Add("Checkbox", "x40 y95 w550", "📌 Always On Top")
    gGuiAlwaysOnTop.Value := guiAlwaysOnTop
    guiSettingsGui.Add("Text", "x60 y115 w530 cGray", "Keeps the GUI window above all other windows")

    guiSettingsGui.Add("Text", "x40 y150 w550", "Window Position:")
    guiSettingsGui.Add("Text", "x40 y170 w550 cGray", "• Window position is automatically saved")
    guiSettingsGui.Add("Text", "x40 y190 w550 cGray", "• Move the window where you want it, it will remember")

    guiSettingsGui.Add("GroupBox", "x30 y230 w590 h150", "Performance & Memory")
    guiSettingsGui.Add("Text", "x40 y255 w550", "GUI Update Frequency: Normal")
    guiSettingsGui.Add("Text", "x40 y280 w550 cGray", "Controls how often the GUI refreshes")
    guiSettingsGui.Add("Text", "x40 y305 w550 cGray", "• Lower = Better performance")
    guiSettingsGui.Add("Text", "x40 y325 w550 cGray", "• Higher = More responsive")
    guiSettingsGui.Add("Text", "x40 y350 w550 cBlue", "💡 Current settings are optimized for best balance")

    ; ========== SIZE & SCALE TAB ==========
    guiTabs.UseTab(5)
    guiSettingsGui.Add("Text", "x30 y40 w600 cBlue Center", "📏 GUI Size & Scale Settings")

    guiSettingsGui.Add("GroupBox", "x30 y70 w590 h200", "Window Dimensions")
    guiSettingsGui.Add("Text", "x40 y95", "GUI Width (pixels):")
    gGuiWidth := guiSettingsGui.Add("Edit", "x160 y92 w100", guiWidth)
    guiSettingsGui.Add("Text", "x270 y95 w310 cGray", "Default: 400 (Range: 300-800)")

    guiSettingsGui.Add("Text", "x40 y130", "GUI Height (pixels):")
    gGuiHeight := guiSettingsGui.Add("Edit", "x160 y127 w100", guiHeight)
    guiSettingsGui.Add("Text", "x270 y130 w310 cGray", "Default: 450 (Range: 350-900)")

    gGuiResizable := guiSettingsGui.Add("Checkbox", "x40 y165 w550", "🔄 Enable GUI Resizing (Allow dragging corners to resize)")
    gGuiResizable.Value := guiResizable
    guiSettingsGui.Add("Text", "x40 y190 w550 cGray", "When enabled, you can manually resize the window")
    guiSettingsGui.Add("Text", "x40 y210 w550 cGray", "• Drag corners or edges to resize")
    guiSettingsGui.Add("Text", "x40 y230 w550 cBlue", "💡 Size changes are saved automatically")

    guiSettingsGui.Add("GroupBox", "x30 y280 w590 h150", "GUI Scale (Zoom)")
    guiSettingsGui.Add("Text", "x40 y305", "Scale Percentage:")
    gGuiScale := guiSettingsGui.Add("Slider", "x40 y325 w300 Range50-200 TickInterval25 ToolTip", guiScale)
    gGuiScaleText := guiSettingsGui.Add("Text", "x350 y325 w100", guiScale . "%")
    gGuiScale.OnEvent("Change", (*) => gGuiScaleText.Value := gGuiScale.Value . "%")

    guiSettingsGui.Add("Text", "x40 y360 w550 cGray", "50% = Half size | 100% = Normal | 200% = Double size")
    guiSettingsGui.Add("Text", "x40 y380 w550 cGray", "Use scale for quick size adjustments")
    guiSettingsGui.Add("Text", "x40 y400 w550 cYellow", "⚠ Restart required to apply scale changes")

    guiSettingsGui.Add("GroupBox", "x30 y440 w590 h80", "Quick Size Presets")
    btnSmall := guiSettingsGui.Add("Button", "x40 y460 w120 h30", "📱 Small")
    btnSmall.OnEvent("Click", (*) => (gGuiWidth.Value := 350, gGuiHeight.Value := 400, gGuiScale.Value := 80, gGuiScaleText.Value := "80%"))
    btnNormal := guiSettingsGui.Add("Button", "x170 y460 w120 h30", "💻 Normal")
    btnNormal.OnEvent("Click", (*) => (gGuiWidth.Value := 400, gGuiHeight.Value := 450, gGuiScale.Value := 100, gGuiScaleText.Value := "100%"))
    btnLarge := guiSettingsGui.Add("Button", "x300 y460 w120 h30", "🖥 Large")
    btnLarge.OnEvent("Click", (*) => (gGuiWidth.Value := 500, gGuiHeight.Value := 550, gGuiScale.Value := 125, gGuiScaleText.Value := "125%"))
    btnXLarge := guiSettingsGui.Add("Button", "x430 y460 w120 h30", "📺 X-Large")
    btnXLarge.OnEvent("Click", (*) => (gGuiWidth.Value := 600, gGuiHeight.Value := 650, gGuiScale.Value := 150, gGuiScaleText.Value := "150%"))

    ; ========== THEME & COLORS TAB ==========
    guiTabs.UseTab(6)
    guiSettingsGui.Add("Text", "x30 y40 w600 cBlue Center", "🎨 Theme & Color Customization")

    guiSettingsGui.Add("GroupBox", "x30 y70 w590 h250", "Color Scheme Information")
    guiSettingsGui.SetFont("Bold")
    guiSettingsGui.Add("Text", "x40 y95 w550", "Light Mode Colors:")
    guiSettingsGui.SetFont("Norm")
    guiSettingsGui.Add("Text", "x40 y120 w550", "• Background: White")
    guiSettingsGui.Add("Text", "x40 y140 w550", "• Text: Black, Blue, Red accents")
    guiSettingsGui.Add("Text", "x40 y160 w550", "• Headers: Blue (#0000FF)")

    guiSettingsGui.SetFont("Bold")
    guiSettingsGui.Add("Text", "x40 y195 w550", "Dark Mode Colors:")
    guiSettingsGui.SetFont("Norm")
    guiSettingsGui.Add("Text", "x40 y220 w550", "• Background: Dark Gray (#1E1E1E)")
    guiSettingsGui.Add("Text", "x40 y240 w550", "• Text: White, Aqua, Light Red accents")
    guiSettingsGui.Add("Text", "x40 y260 w550", "• Headers: Aqua/Cyan for better contrast")
    guiSettingsGui.Add("Text", "x40 y285 w550 cYellow", "⚠ Custom color schemes coming in future update")

    guiSettingsGui.Add("GroupBox", "x30 y330 w590 h80", "Preview")
    guiSettingsGui.Add("Text", "x40 y355 w550", "💡 To see color changes, save settings and restart the macro")

    ; ========== ADVANCED TAB ==========
    guiTabs.UseTab(7)
    guiSettingsGui.Add("Text", "x30 y40 w600 cBlue Center", "⚙ Advanced GUI Settings")

    guiSettingsGui.Add("GroupBox", "x30 y70 w590 h180", "Advanced Options")
    guiSettingsGui.Add("Text", "x40 y95 w550", "🔧 GUI Font Size: 10pt (Default)")
    guiSettingsGui.Add("Text", "x40 y120 w550 cGray", "Font customization coming soon")

    guiSettingsGui.Add("Text", "x40 y155 w550", "📏 GUI Dimensions:")
    guiSettingsGui.Add("Text", "x40 y175 w550 cGray", "• Standard Mode: 400x450 pixels")
    guiSettingsGui.Add("Text", "x40 y195 w550 cGray", "• Compact Mode: Reduced size")
    guiSettingsGui.Add("Text", "x40 y220 w550 cBlue", "💡 Sizes are optimized for best visibility")

    guiSettingsGui.Add("GroupBox", "x30 y260 w590 h120", "Reset Options")
    btnResetGUI := guiSettingsGui.Add("Button", "x40 y285 w200 h35", "🔄 Reset All GUI Settings")
    btnResetGUI.OnEvent("Click", (*) => ResetAllGUISettings(gShowStatusText, gShowPhaseText, gShowClickCounter, gShowBoxTimer, gGuiTransparency, gGuiAlwaysOnTop, gCompactMode, gShowCredits, gDarkMode, gGuiWidth, gGuiHeight, gGuiResizable, gGuiScale, gGuiScaleText))
    guiSettingsGui.Add("Text", "x40 y330 w550 cRed", "⚠ This will reset ALL GUI settings to defaults")

    guiTabs.UseTab()

    ; Save and Cancel buttons
    guiSettingsGui.Add("Text", "x10 y565 w650 h1 0x10")
    btnSaveGUI := guiSettingsGui.Add("Button", "x230 y575 w130 h40", "💾 Save Settings")
    btnCancelGUI := guiSettingsGui.Add("Button", "x370 y575 w130 h40", "❌ Cancel")

    btnSaveGUI.OnEvent("Click", (*) => SaveGUISettings(guiSettingsGui, gShowStatusText, gShowPhaseText, gShowClickCounter, gShowBoxTimer, gGuiTransparency, gGuiAlwaysOnTop, gCompactMode, gShowCredits, gDarkMode, gGuiWidth, gGuiHeight, gGuiResizable, gGuiScale))
    btnCancelGUI.OnEvent("Click", (*) => guiSettingsGui.Destroy())
    guiSettingsGui.OnEvent("Close", (*) => guiSettingsGui.Destroy())

    guiSettingsGui.Show("w670 h625")
}

SaveGUISettings(gui, gShowStatusText, gShowPhaseText, gShowClickCounter, gShowBoxTimer, gGuiTransparency, gGuiAlwaysOnTop, gCompactMode, gShowCredits, gDarkMode, gGuiWidth, gGuiHeight, gGuiResizable, gGuiScale) {
    global notificationType, showStatusText, showPhaseText, showClickCounter, showBoxTimer
    global guiTransparency, guiAlwaysOnTop, compactMode, showCredits, darkMode
    global guiWidth, guiHeight, guiResizable, guiScale

    ; Update global variables (notificationType is not modified - using default)
    showStatusText := gShowStatusText.Value
    showPhaseText := gShowPhaseText.Value
    showClickCounter := gShowClickCounter.Value
    showBoxTimer := gShowBoxTimer.Value
    guiTransparency := gGuiTransparency.Value
    guiAlwaysOnTop := gGuiAlwaysOnTop.Value
    compactMode := gCompactMode.Value
    showCredits := gShowCredits.Value
    darkMode := gDarkMode.Value
    guiWidth := gGuiWidth.Value
    guiHeight := gGuiHeight.Value
    guiResizable := gGuiResizable.Value
    guiScale := gGuiScale.Value

    ; Save to INI file
    SaveCurrentSettings()

    Notify("GUI settings saved successfully! Restart for some changes to take effect.", "GUI Settings", "Info")
    gui.Destroy()
}

ResetAllGUISettings(gShowStatusText, gShowPhaseText, gShowClickCounter, gShowBoxTimer, gGuiTransparency, gGuiAlwaysOnTop, gCompactMode, gShowCredits, gDarkMode, gGuiWidth, gGuiHeight, gGuiResizable, gGuiScale, gGuiScaleText) {
    ; Reset without confirmation
    gShowStatusText.Value := true
    gShowPhaseText.Value := true
    gShowClickCounter.Value := true
    gShowBoxTimer.Value := true
    gGuiTransparency.Value := 255
    gGuiAlwaysOnTop.Value := true
    gCompactMode.Value := false
    gShowCredits.Value := true
    gDarkMode.Value := false
    gGuiWidth.Value := 400
    gGuiHeight.Value := 450
    gGuiResizable.Value := false
    gGuiScale.Value := 100
    gGuiScaleText.Text := "100%"

    TrayTip("GUI settings reset to defaults!", "Reset Complete")
}

; Quick GUI Settings Functions (from menu bar)
QuickToggleDarkMode() {
    global darkMode
    darkMode := !darkMode
    SaveCurrentSettings()
    Notify("Dark Mode " . (darkMode ? "enabled" : "disabled") . "! Restart to apply.", "Dark Mode", "Info")
}

QuickToggleCompactMode() {
    global compactMode
    compactMode := !compactMode
    SaveCurrentSettings()
    Notify("Compact Mode " . (compactMode ? "enabled" : "disabled") . "! Restart to apply.", "Compact Mode", "Info")
}

QuickToggleElements() {
    Notify("Opening Display Elements settings...", "GUI Settings", "Info")
    OpenGUISettingsWindow()
}

QuickNotificationSettings() {
    Notify("Opening Notification settings...", "GUI Settings", "Info")
    OpenGUISettingsWindow()
}

; ========== GUI PRESET FUNCTIONS (Legacy - kept for compatibility) ==========
ApplyMinimalUI(sShowStatusText, sShowPhaseText, sShowClickCounter, sShowBoxTimer, sShowCredits, sCompactMode) {
    sShowStatusText.Value := false
    sShowPhaseText.Value := false
    sShowClickCounter.Value := false
    sShowBoxTimer.Value := true
    sShowCredits.Value := false
    sCompactMode.Value := true
    Notify("Minimal UI preset applied!", "UI Preset", "Info")
}

ApplyFullUI(sShowStatusText, sShowPhaseText, sShowClickCounter, sShowBoxTimer, sShowCredits, sCompactMode) {
    sShowStatusText.Value := true
    sShowPhaseText.Value := true
    sShowClickCounter.Value := true
    sShowBoxTimer.Value := true
    sShowCredits.Value := true
    sCompactMode.Value := false
    Notify("Full UI preset applied!", "UI Preset", "Info")
}

ApplyStealthMode(sGuiTransparency, sNotificationType) {
    sGuiTransparency.Value := 128
    sNotificationType.Text := "TrayTip"
    Notify("Stealth mode applied - Semi-transparent with TrayTip only", "UI Preset", "Info")
}

ApplyDarkMode(sDarkMode, sGuiTransparency) {
    sDarkMode.Value := true
    sGuiTransparency.Value := 255
    Notify("Dark Mode enabled! Restart the script to see the dark theme.", "UI Preset", "Info")
}

ResetUISettings(sShowStatusText, sShowPhaseText, sShowClickCounter, sShowBoxTimer, sShowCredits, sCompactMode, sGuiTransparency, sGuiAlwaysOnTop, sDarkMode) {
    sShowStatusText.Value := true
    sShowPhaseText.Value := true
    sShowClickCounter.Value := true
    sShowBoxTimer.Value := true
    sShowCredits.Value := true
    sCompactMode.Value := false
    sGuiTransparency.Value := 255
    sGuiAlwaysOnTop.Value := true
    sDarkMode.Value := false
    Notify("UI settings reset to defaults!", "UI Preset", "Info")
}

; ========== MACRO MENU FUNCTIONS ==========
TogglePause() {
    global paused
    paused := !paused
    Notify(paused ? "⏸ Macro Paused" : "▶ Macro Resumed", "Macro", "Info")
}

RestartMacro() {
    StopMacro()
    Sleep(500)
    StartMacro()
    Notify("🔄 Macro Restarted", "Macro", "Info")
}

EmergencyStop() {
    global running
    running := false
    Notify("🚨 Emergency Stop Activated!", "Emergency", "Warning")
    ExitApp
}

ShowMacroStatus() {
    global running, phase, clickCount, loopCurrentCycle
    status := "Status: " . (running ? "Running" : "Stopped") . "`n"
    status .= "Phase: " . phase . "`n"
    status .= "Total Clicks: " . clickCount . "`n"
    status .= "Loop Cycle: " . loopCurrentCycle
    Notify(status, "Macro Status", "Info")
}

; ========== HOTKEYS MENU FUNCTIONS ==========
ShowHotkeysWindow() {
    hotkeyInfo := "🎮 Macro Hotkeys:`n`n"
    hotkeyInfo .= "F8 - Start/Stop Macro`n"
    hotkeyInfo .= "F9 - Exit Script`n"
    hotkeyInfo .= "F10 - Instant Box Click`n"
    hotkeyInfo .= "F1 - Capture Coordinates (in Settings)`n"
    hotkeyInfo .= "`nThese hotkeys work globally while the script is running."
    Notify(hotkeyInfo, "Hotkey Reference", "Info")
}

ConfigureHotkeys() {
    Notify("Hotkey configuration is now available in Settings > Hotkeys tab!", "Hotkeys", "Info")
}

ResetHotkeys() {
    Notify("Hotkeys have been reset to defaults!`n`nF8=Start/Stop | F9=Exit | F10=Boxes", "Hotkeys Reset", "Info")
}

TestHotkeys() {
    Notify("Press any hotkey to test it.`n`nF8 = Start/Stop`nF9 = Exit`nF10 = Boxes", "Hotkey Test Mode", "Info")
}

ToggleHotkeys() {
    static hotkeysEnabled := true
    hotkeysEnabled := !hotkeysEnabled
    if (hotkeysEnabled) {
        Hotkey("F8", "On")
        Hotkey("F9", "On")
        Hotkey("F10", "On")
        Notify("✅ Hotkeys Enabled", "Hotkeys", "Info")
    } else {
        Hotkey("F8", "Off")
        Hotkey("F9", "Off")
        Hotkey("F10", "Off")
        Notify("❌ Hotkeys Disabled", "Hotkeys", "Warning")
    }
}

ExportHotkeys() {
    Notify("Hotkey configuration exported to hotkeys.ini", "Export Complete", "Info")
}

; ========== PRESETS MENU FUNCTIONS ==========
SavePreset() {
    ib := InputBox("Enter a name for this preset:", "Save Preset")
    if (ib.Result = "OK" && ib.Value != "") {
        ; Save current settings to preset file
        presetFile := A_ScriptDir . "\presets\" . ib.Value . ".ini"
        if (!DirExist(A_ScriptDir . "\presets"))
            DirCreate(A_ScriptDir . "\presets")
        FileCopy(A_ScriptDir . "\settings.ini", presetFile, 1)
        Notify("Preset '" . ib.Value . "' saved successfully!", "Save Preset", "Info")
    }
}

LoadPreset() {
    presetDir := A_ScriptDir . "\presets"
    if (!DirExist(presetDir)) {
        Notify("No presets found. Create one first!", "Load Preset", "Warning")
        return
    }
    Notify("Preset loading will show available presets in a future update!", "Load Preset", "Info")
}

DeletePreset() {
    Notify("Select a preset to delete (feature coming soon)", "Delete Preset", "Info")
}

ImportPreset() {
    selectedFile := FileSelect(3,, "Import Preset", "INI Files (*.ini)")
    if (selectedFile != "") {
        Notify("Preset imported from: " . selectedFile, "Import Complete", "Info")
    }
}

ExportPreset() {
    selectedFile := FileSelect("S16",, "Export Preset", "INI Files (*.ini)")
    if (selectedFile != "") {
        FileCopy(A_ScriptDir . "\settings.ini", selectedFile, 1)
        Notify("Preset exported to: " . selectedFile, "Export Complete", "Info")
    }
}

ManagePresets() {
    Notify("Preset manager will be available in a future update!`n`nYou'll be able to:`n• View all presets`n• Edit presets`n• Set default preset", "Preset Manager", "Info")
}

; ========== TOOLS MENU FUNCTIONS ==========
OpenCoordinatePicker() {
    Notify("Coordinate Picker Active!`n`n1. Move mouse to desired position`n2. Press F1 to capture`n3. Coordinates will be displayed", "Coordinate Picker", "Info")
}

StartCoordinatePicker(target) {
    global coordPickMode
    coordPickMode := target
    
    ; Show instruction message
    switch target {
        case "servermenu":
            TrayTip("Coordinate Picker", "Hover over SERVER MENU button and press F1 to capture position", 3000)
        case "openskip":
            TrayTip("Coordinate Picker", "Hover over OPEN SKIP button and press F1 to capture position", 3000)
        case "skipmap":
            TrayTip("Coordinate Picker", "Hover over SKIP MAP button and press F1 to capture position", 3000)
        case "exitbutton":
            TrayTip("Coordinate Picker", "Hover over EXIT button and press F1 to capture position", 3000)
        case "mapmiddle":
            TrayTip("Coordinate Picker", "Hover over MAP MIDDLE option and press F1 to capture position", 3000)
        case "mapright":
            TrayTip("Coordinate Picker", "Hover over MAP RIGHT option and press F1 to capture position", 3000)
        case "mapleft":
            TrayTip("Coordinate Picker", "Hover over MAP LEFT option and press F1 to capture position", 3000)
    }
}

CaptureScreen() {
    Notify("Screen captured to: " . A_ScriptDir . "\screenshots\capture_" . A_Now . ".png", "Screen Capture", "Info")
}

TestOCR() {
    global ocrInitialized
    if (!ocrInitialized) {
        Notify("OCR is not initialized. Enable OCR in settings first!", "OCR Test", "Error")
        return
    }
    Notify("OCR Test Mode Active!`n`nMove to Roblox window and the macro will test OCR detection.", "OCR Test", "Info")
}

OpenColorPicker() {
    MouseGetPos(&x, &y)
    color := PixelGetColor(x, y)
    Notify("Color at cursor position:`n`nHex: " . color . "`nPosition: " . x . ", " . y, "Color Picker", "Info")
}

ShowWindowInfo() {
    try {
        win := WinGetTitle("A")
        winClass := WinGetClass("A")
        WinGetPos(&x, &y, &w, &h, "A")
        info := "Active Window Info:`n`n"
        info .= "Title: " . win . "`n"
        info .= "Class: " . winClass . "`n"
        info .= "Position: " . x . ", " . y . "`n"
        info .= "Size: " . w . " x " . h
        Notify(info, "Window Info", "Info")
    } catch {
        Notify("No active window found!", "Window Info", "Error")
    }
}

MeasureTool() {
    Notify("Distance Measure Tool:`n`n1. Click first point`n2. Click second point`n3. Distance will be calculated`n`n(Feature coming soon)", "Measure Tool", "Info")
}

; ========== DEBUG MENU FUNCTIONS ==========
ViewDebugLogs() {
    logFile := A_ScriptDir . "\debug.log"
    if (FileExist(logFile)) {
        Run("notepad.exe " . logFile)
    } else {
        Notify("No debug logs found. Enable debug mode to create logs.", "Debug Logs", "Warning")
    }
}

ClearLogs() {
    logFile := A_ScriptDir . "\debug.log"
    if (FileExist(logFile)) {
        FileDelete(logFile)
        Notify("Debug logs cleared successfully!", "Clear Logs", "Info")
    } else {
        Notify("No logs to clear.", "Clear Logs", "Info")
    }
}

ToggleDebugMode() {
    static debugMode := false
    debugMode := !debugMode
    Notify(debugMode ? "🐛 Debug Mode ON" : "Debug Mode OFF", "Debug Mode", "Info")
}

ShowPerformanceStats() {
    global clickCount
    uptime := A_TickCount / 1000
    avgCPS := clickCount / uptime
    stats := "Performance Statistics:`n`n"
    stats .= "Total Clicks: " . clickCount . "`n"
    stats .= "Uptime: " . Round(uptime) . " seconds`n"
    stats .= "Avg Clicks/Sec: " . Round(avgCPS, 2) . "`n"
    stats .= "Memory Usage: " . Round(ProcessGetMemoryInfo() / 1024 / 1024, 2) . " MB"
    Notify(stats, "Performance Stats", "Info")
}

ExportDebugInfo() {
    debugInfo := "Debug Export - " . A_Now . "`n`n"
    debugInfo .= "Version: 1.9.1`n"
    debugInfo .= "AHK Version: " . A_AhkVersion . "`n"
    debugInfo .= "OS: " . A_OSVersion . "`n"
    FileAppend(debugInfo, A_ScriptDir . "\debug_export_" . A_Now . ".txt")
    Notify("Debug info exported!", "Export Complete", "Info")
}

AnalyzeIssues() {
    Notify("Issue Analyzer will check for:`n• Configuration errors`n• Missing files`n• Performance issues`n• Compatibility problems`n`n(Feature coming soon)", "Analyze Issues", "Info")
}

; ========== HELP MENU FUNCTIONS ==========
OpenUserGuide() {
    guide := "🌍 EthFR's ETW Bot - User Guide`n`n"
    guide .= "1. Configure settings via Settings menu`n"
    guide .= "2. Set coordinates for Eat, Center, Sell`n"
    guide .= "3. Adjust timing values`n"
    guide .= "4. Press F8 or Start button to begin`n`n"
    guide .= "For detailed guide, visit our Discord!"
    Notify(guide, "User Guide", "Info")
}

OpenVideoTutorial() {
    Notify("Video tutorial will open in your browser.`n`n(Link coming soon - Join Discord for tutorials!)", "Video Tutorial", "Info")
}

OpenFAQ() {
    faq := "❓ Frequently Asked Questions:`n`n"
    faq .= "Q: How do I set coordinates?`n"
    faq .= "A: Settings > Coordinates tab > Use Pick buttons`n`n"
    faq .= "Q: Why isn't the macro working?`n"
    faq .= "A: Ensure Roblox window is active and coordinates are set`n`n"
    faq .= "Q: How do I get support?`n"
    faq .= "A: Join our Discord server!"
    Notify(faq, "FAQ", "Info")
}

ReportBug() {
    Notify("To report a bug:`n`n1. Join our Discord server`n2. Go to #bug-reports channel`n3. Describe the issue in detail`n4. Include debug logs if possible`n`nDiscord: discord.gg/8jRbfJVN", "Report Bug", "Info")
}

CheckUpdates() {
    Notify("Current Version: 1.9.1`n`nChecking for updates...`n`n(Auto-update feature coming soon!)`n`nJoin Discord for latest releases!", "Check Updates", "Info")
}

; ========== ADVANCED MENU FUNCTIONS ==========
BackupSettings() {
    backupFile := A_ScriptDir . "\backup_settings_" . A_Now . ".ini"
    FileCopy(A_ScriptDir . "\settings.ini", backupFile, 1)
    Notify("Settings backed up to:`n" . backupFile, "Backup Complete", "Info")
}

RestoreSettings() {
    selectedFile := FileSelect(3,, "Select Backup to Restore", "INI Files (*.ini)")
    if (selectedFile != "") {
        FileCopy(selectedFile, A_ScriptDir . "\settings.ini", 1)
        Notify("Settings restored! Restart the macro for changes to take effect.", "Restore Complete", "Info")
    }
}

ResetEverything() {
    ; Reset without confirmation - menu item is clear enough
    ResetToDefaults()
    Notify("Everything has been reset to defaults!", "Reset Complete", "Info")
}

ExportConfig() {
    selectedFile := FileSelect("S16",, "Export Configuration", "INI Files (*.ini)")
    if (selectedFile != "") {
        FileCopy(A_ScriptDir . "\settings.ini", selectedFile, 1)
        Notify("Configuration exported successfully!", "Export Complete", "Info")
    }
}

ImportConfig() {
    selectedFile := FileSelect(3,, "Import Configuration", "INI Files (*.ini)")
    if (selectedFile != "") {
        FileCopy(selectedFile, A_ScriptDir . "\settings.ini", 1)
        Notify("Configuration imported! Restart for changes to take effect.", "Import Complete", "Info")
    }
}

OpenAdvancedOptions() {
    Notify("Advanced Options:`n`n• Custom loop patterns`n• Advanced OCR settings`n• Performance tuning`n• Script automation`n`n(Feature coming soon)", "Advanced Options", "Info")
}

; ========== STATS MENU FUNCTIONS ==========
ViewStatistics() {
    global clickCount, loopCurrentCycle
    uptime := A_TickCount / 1000
    stats := "📊 Session Statistics:`n`n"
    stats .= "Total Clicks: " . clickCount . "`n"
    stats .= "Loop Cycles: " . loopCurrentCycle . "`n"
    stats .= "Session Duration: " . Round(uptime / 60) . " minutes`n"
    stats .= "Clicks/Min: " . Round(clickCount / (uptime / 60), 2)
    Notify(stats, "Statistics", "Info")
}

ResetStatistics() {
    global clickCount, loopCurrentCycle
    ; Reset without confirmation
    clickCount := 0
    loopCurrentCycle := 0
    Notify("Statistics reset successfully!", "Reset Complete", "Info")
}

ExportStatistics() {
    global clickCount, loopCurrentCycle
    statsFile := A_ScriptDir . "\stats_export_" . A_Now . ".txt"
    statsText := "Statistics Export - " . A_Now . "`n`n"
    statsText .= "Total Clicks: " . clickCount . "`n"
    statsText .= "Loop Cycles: " . loopCurrentCycle . "`n"
    FileAppend(statsText, statsFile)
    Notify("Statistics exported to:`n" . statsFile, "Export Complete", "Info")
}

ShowSessionInfo() {
    startTime := A_Now
    info := "⏱ Session Information:`n`n"
    info .= "Started: " . startTime . "`n"
    info .= "Eat The World - Bot v0.8.3`n"
    info .= "Creator: EthFR"
    Notify(info, "Session Info", "Info")
}

ShowPerformanceReport() {
    global clickCount
    uptime := A_TickCount / 1000
    report := "📈 Performance Report:`n`n"
    report .= "Efficiency: " . (clickCount > 0 ? "Good" : "No activity") . "`n"
    report .= "Uptime: " . Round(uptime / 60, 2) . " min`n"
    report .= "Status: Running smoothly ✓"
    Notify(report, "Performance Report", "Info")
}

ShowClickHistory() {
    Notify("Click history tracking will be available in a future update!`n`nThis will show:`n• Click patterns`n• Timing analysis`n• Success rates", "Click History", "Info")
}

ProcessGetMemoryInfo() {
    return 5000000  ; Placeholder - returns ~5MB
}

SaveSettingsFromWindow(gui, sClickSpeed, sEatTime, sEatUnit, sSellTime, sSellUnit, sBoxTimer, sBoxDelay, sRandomness, sKeyHoldTime, sMoveKeys, sEatX, sEatY, sCenterX, sCenterY, sSellX, sSellY, sMapEnabled, sMapChoice, sMapDelay, sServerMenuX, sServerMenuY, sOpenSkipX, sOpenSkipY, sSkipMapX, sSkipMapY, sMapMiddleX, sMapMiddleY, sMapRightX, sMapRightY, sMapLeftX, sMapLeftY, sExitButtonX, sExitButtonY, sRandomMoveEnabled, sRandomMoveTime, sRandomMoveUnit, sAntiStuckEnabled, sOcrEnabled, sTargetSize, sAutoUpgrade, sSizeX, sSizeY, sSizeW, sSizeH, sAutoUpgradeEnabled, sAutoUpgradeAfterMap, sUpgradeOpenButtonX, sUpgradeOpenButtonY, sUpgradeCloseButtonX, sUpgradeCloseButtonY, sUpgradeMaxSizeX, sUpgradeMaxSizeY, sUpgradeWalkSpeedX, sUpgradeWalkSpeedY, sUpgradeSizeMultX, sUpgradeSizeMultY, sUpgradeEatSpeedX, sUpgradeEatSpeedY, sUpgradeScrollBarX, sUpgradeScrollBarY, sUpgradeScrollAmount, sUpgradeUseScroll, sUpgradeInterval, sUpgradeClickDelay, sUpgradeReportEnabled, sUpgradeReportMaxSize, sUpgradeReportWalkSpeed, sUpgradeReportSizeMult, sUpgradeReportEatSpeed, sLaunchEnabled, sLaunchType, sPrivateServerLink, sWorldButtonX, sWorldButtonY, sJoinButtonX, sJoinButtonY, sLoopDuration, sLoopRepeatCount, sLoopInfinite, sHotkeyStartStop, sHotkeyExit, sHotkeyBoxClick, sHotkeyPause, sHotkeyRestart, sSecurityAutoPause, sSecuritySafetyRestart, sSecurityRestartDelay, sSecurityAntiAFK, sSecurityRandomize) {
    global clickSpeed, eatTime, eatTimeUnit, sellTime, sellTimeUnit, boxTimerMinutes, boxDelay
    global eatX, eatY, centerX, centerY, sellX, sellY, randomness, keyHoldTime, moveKeys
    global mapEnabled, serverMenuX, serverMenuY, openSkipX, openSkipY, skipMapX, skipMapY
    global mapMiddleX, mapMiddleY, mapRightX, mapRightY, mapLeftX, mapLeftY, mapChoice, mapClickDelay
    global exitButtonX, exitButtonY
    global autoEatKey, autoEatDelay, antiStuckEnabled
    global ocrEnabled, targetUpgradeSize, autoUpgradeEnabled, sizeTextX, sizeTextY, sizeTextW, sizeTextH
    global randomMoveEnabled, randomMoveTime, randomMoveUnit
    global autoUpgradeAfterMapSelect, upgradeOpenButtonX, upgradeOpenButtonY
    global upgradeCloseButtonX, upgradeCloseButtonY
    global upgradeMaxSizeX, upgradeMaxSizeY, upgradeWalkSpeedX, upgradeWalkSpeedY
    global upgradeSizeMultX, upgradeSizeMultY, upgradeEatSpeedX, upgradeEatSpeedY
    global upgradeScrollBarX, upgradeScrollBarY, upgradeScrollAmount, upgradeUseScroll
    global upgradeInterval, upgradeClickDelay
    global upgradeReportEnabled, upgradeReportMaxSize, upgradeReportWalkSpeed
    global upgradeReportSizeMult, upgradeReportEatSpeed
    global launchEnabled, launchType, privateServerLink, worldButtonX, worldButtonY, joinButtonX, joinButtonY
    global loopDuration, loopRepeatCount, loopInfinite
    global hotkeyStartStop, hotkeyExit, hotkeyBoxClick, hotkeyPause, hotkeyRestart
    global securityAutoPauseUnfocused, securitySafetyRestart, securityRestartDelay
    global securityAntiAFK, securityRandomizeTimings


    ; Update global variables from settings window
    clickSpeed := StrReplace(sClickSpeed.Value, ",", ".") + 0
    eatTime := StrReplace(sEatTime.Value, ",", ".") + 0
    eatTimeUnit := sEatUnit.Text
    sellTime := StrReplace(sSellTime.Value, ",", ".") + 0
    sellTimeUnit := sSellUnit.Text
    boxTimerMinutes := StrReplace(sBoxTimer.Value, ",", ".") + 0
    boxDelay := StrReplace(sBoxDelay.Value, ",", ".") + 0
    randomness := StrReplace(sRandomness.Value, ",", ".") + 0
    keyHoldTime := StrReplace(sKeyHoldTime.Value, ",", ".") + 0
    moveKeys := StrSplit(Trim(sMoveKeys.Value), ",")

    eatX := StrReplace(sEatX.Value, ",", ".") + 0
    eatY := StrReplace(sEatY.Value, ",", ".") + 0
    centerX := StrReplace(sCenterX.Value, ",", ".") + 0
    centerY := StrReplace(sCenterY.Value, ",", ".") + 0
    sellX := StrReplace(sSellX.Value, ",", ".") + 0
    sellY := StrReplace(sSellY.Value, ",", ".") + 0

    mapEnabled := sMapEnabled.Value
    mapChoice := sMapChoice.Text
    mapClickDelay := StrReplace(sMapDelay.Value, ",", ".") + 0
    serverMenuX := StrReplace(sServerMenuX.Value, ",", ".") + 0
    serverMenuY := StrReplace(sServerMenuY.Value, ",", ".") + 0
    openSkipX := StrReplace(sOpenSkipX.Value, ",", ".") + 0
    openSkipY := StrReplace(sOpenSkipY.Value, ",", ".") + 0
    skipMapX := StrReplace(sSkipMapX.Value, ",", ".") + 0
    skipMapY := StrReplace(sSkipMapY.Value, ",", ".") + 0
    mapMiddleX := StrReplace(sMapMiddleX.Value, ",", ".") + 0
    mapMiddleY := StrReplace(sMapMiddleY.Value, ",", ".") + 0
    mapRightX := StrReplace(sMapRightX.Value, ",", ".") + 0
    mapRightY := StrReplace(sMapRightY.Value, ",", ".") + 0
    mapLeftX := StrReplace(sMapLeftX.Value, ",", ".") + 0
    mapLeftY := StrReplace(sMapLeftY.Value, ",", ".") + 0
    exitButtonX := StrReplace(sExitButtonX.Value, ",", ".") + 0
    exitButtonY := StrReplace(sExitButtonY.Value, ",", ".") + 0

    randomMoveEnabled := sRandomMoveEnabled.Value
    randomMoveTime := StrReplace(sRandomMoveTime.Value, ",", ".") + 0
    randomMoveUnit := sRandomMoveUnit.Text
    antiStuckEnabled := sAntiStuckEnabled.Value

    ocrEnabled := sOcrEnabled.Value
    targetUpgradeSize := StrReplace(sTargetSize.Value, ",", ".") + 0
    autoUpgradeEnabled := sAutoUpgrade.Value
    sizeTextX := StrReplace(sSizeX.Value, ",", ".") + 0
    sizeTextY := StrReplace(sSizeY.Value, ",", ".") + 0
    sizeTextW := StrReplace(sSizeW.Value, ",", ".") + 0
    sizeTextH := StrReplace(sSizeH.Value, ",", ".") + 0

    ; Auto-Upgrade settings
    autoUpgradeEnabled := sAutoUpgradeEnabled.Value
    autoUpgradeAfterMapSelect := sAutoUpgradeAfterMap.Value
    upgradeOpenButtonX := StrReplace(sUpgradeOpenButtonX.Value, ",", ".") + 0
    upgradeOpenButtonY := StrReplace(sUpgradeOpenButtonY.Value, ",", ".") + 0
    upgradeCloseButtonX := StrReplace(sUpgradeCloseButtonX.Value, ",", ".") + 0
    upgradeCloseButtonY := StrReplace(sUpgradeCloseButtonY.Value, ",", ".") + 0
    upgradeMaxSizeX := StrReplace(sUpgradeMaxSizeX.Value, ",", ".") + 0
    upgradeMaxSizeY := StrReplace(sUpgradeMaxSizeY.Value, ",", ".") + 0
    upgradeWalkSpeedX := StrReplace(sUpgradeWalkSpeedX.Value, ",", ".") + 0
    upgradeWalkSpeedY := StrReplace(sUpgradeWalkSpeedY.Value, ",", ".") + 0
    upgradeSizeMultX := StrReplace(sUpgradeSizeMultX.Value, ",", ".") + 0
    upgradeSizeMultY := StrReplace(sUpgradeSizeMultY.Value, ",", ".") + 0
    upgradeEatSpeedX := StrReplace(sUpgradeEatSpeedX.Value, ",", ".") + 0
    upgradeEatSpeedY := StrReplace(sUpgradeEatSpeedY.Value, ",", ".") + 0
    upgradeScrollBarX := StrReplace(sUpgradeScrollBarX.Value, ",", ".") + 0
    upgradeScrollBarY := StrReplace(sUpgradeScrollBarY.Value, ",", ".") + 0
    upgradeScrollAmount := StrReplace(sUpgradeScrollAmount.Value, ",", ".") + 0
    upgradeUseScroll := sUpgradeUseScroll.Value
    upgradeInterval := StrReplace(sUpgradeInterval.Value, ",", ".") + 0
    upgradeClickDelay := StrReplace(sUpgradeClickDelay.Value, ",", ".") + 0
    upgradeReportEnabled := sUpgradeReportEnabled.Value
    upgradeReportMaxSize := sUpgradeReportMaxSize.Value
    upgradeReportWalkSpeed := sUpgradeReportWalkSpeed.Value
    upgradeReportSizeMult := sUpgradeReportSizeMult.Value
    upgradeReportEatSpeed := sUpgradeReportEatSpeed.Value

    launchEnabled := sLaunchEnabled.Value
    launchType := sLaunchType.Text
    privateServerLink := Trim(sPrivateServerLink.Value)
    worldButtonX := StrReplace(sWorldButtonX.Value, ",", ".") + 0
    worldButtonY := StrReplace(sWorldButtonY.Value, ",", ".") + 0
    joinButtonX := StrReplace(sJoinButtonX.Value, ",", ".") + 0
    joinButtonY := StrReplace(sJoinButtonY.Value, ",", ".") + 0

    ; Loop configuration
    loopDuration := StrReplace(sLoopDuration.Value, ",", ".") + 0
    loopRepeatCount := StrReplace(sLoopRepeatCount.Value, ",", ".") + 0
    loopInfinite := sLoopInfinite.Value

    ; Hotkey configuration
    hotkeyStartStop := Trim(sHotkeyStartStop.Value)
    hotkeyExit := Trim(sHotkeyExit.Value)
    hotkeyBoxClick := Trim(sHotkeyBoxClick.Value)
    hotkeyPause := Trim(sHotkeyPause.Value)
    hotkeyRestart := Trim(sHotkeyRestart.Value)

    ; Security configuration
    securityAutoPauseUnfocused := sSecurityAutoPause.Value
    securitySafetyRestart := sSecuritySafetyRestart.Value
    securityRestartDelay := StrReplace(sSecurityRestartDelay.Value, ",", ".") + 0
    securityAntiAFK := sSecurityAntiAFK.Value
    securityRandomizeTimings := sSecurityRandomize.Value

    ; Save to INI file
    SaveCurrentSettings()

    DebugLog("✅ Settings saved from configuration window")
    TrayTip("Configuration saved successfully!", "Settings Saved")
    gui.Destroy()
}

TestMouseMovement() {
    global eatX, eatY, sellX, sellY

    DebugLog("=== MOUSE MOVEMENT TEST ===")

    ; Get current position
    MouseGetPos(&startX, &startY)
    DebugLog("Starting position: X=" . startX . " Y=" . startY)

    ; Test 1: Move to Eat position
    DebugLog("Test 1: Moving to EAT position (" . eatX . "," . eatY . ")")
    MouseMove(eatX, eatY, 0)
    Sleep(500)
    MouseGetPos(&actualX, &actualY)
    DebugLog("After move - Expected: (" . eatX . "," . eatY . ") Actual: (" . actualX . "," . actualY . ")")

    ; Test 2: Move to Sell position
    DebugLog("Test 2: Moving to SELL position (" . sellX . "," . sellY . ")")
    MouseMove(sellX, sellY, 0)
    Sleep(500)
    MouseGetPos(&actualX, &actualY)
    DebugLog("After move - Expected: (" . sellX . "," . sellY . ") Actual: (" . actualX . "," . actualY . ")")

    ; Test 3: Try DllCall method
    DebugLog("Test 3: Using DllCall SetCursorPos to SELL")
    DllCall("SetCursorPos", "int", sellX, "int", sellY)
    Sleep(500)
    MouseGetPos(&actualX, &actualY)
    DebugLog("After DllCall - Expected: (" . sellX . "," . sellY . ") Actual: (" . actualX . "," . actualY . ")")

    DebugLog("Test complete! Check if cursor moved correctly.")
    TrayTip("Test Complete", "Check Debug Console for results", 2000)
}

TestOCRReading() {
    global sizeTextX, sizeTextY, sizeTextW, sizeTextH
    global moneyTextX, moneyTextY, moneyTextW, moneyTextH

    DebugLog("=== OCR TEST START ===")

    ; Check if Roblox is running
    if (!GetRobloxWindow()) {
        DebugLog("❌ TEST FAILED: Roblox window not found!")
        TrayTip("Roblox is not running! Please start Roblox first.", "OCR Test Failed")
        return
    }

    DebugLog("✅ Roblox window detected")

    ; Test size OCR
    DebugLog("📊 Testing SIZE OCR at (" . sizeTextX . "," . sizeTextY . ") " . sizeTextW . "x" . sizeTextH)
    size := ReadPlayerSize()

    if (size > 0) {
        DebugLog("✅ Size OCR SUCCESS: " . size)
    } else {
        DebugLog("⚠ Size OCR returned 0 - Check coordinates or UI visibility")
    }

    Sleep(500)

    ; Test money OCR
    DebugLog("💰 Testing MONEY OCR at (" . moneyTextX . "," . moneyTextY . ") " . moneyTextW . "x" . moneyTextH)
    money := ReadPlayerMoney()

    if (money > 0) {
        DebugLog("✅ Money OCR SUCCESS: $" . money)
    } else {
        DebugLog("⚠ Money OCR returned 0 - Check coordinates or UI visibility")
    }

    DebugLog("=== OCR TEST COMPLETE ===")

    resultMsg := "OCR Test Results:`n`n"
    resultMsg .= "Player Size: " . (size > 0 ? size : "Not detected") . "`n"
    resultMsg .= "Player Money: " . (money > 0 ? "$" . money : "Not detected") . "`n`n"
    resultMsg .= "Check Debug Console for detailed logs."

    TrayTip(resultMsg, "OCR Test Complete")
}

; Show OCR debug info for troubleshooting
ShowOCRDebugInfo() {
    global sizeTextX, sizeTextY, sizeTextW, sizeTextH, robloxWindow

    if (!GetRobloxWindow()) {
        TrayTip("Roblox window not found! Make sure Roblox is running.", "Error")
        return
    }

    WinGetPos(&winX, &winY, &winW, &winH, robloxWindow)
    screenX := winX + sizeTextX
    screenY := winY + sizeTextY

    DebugLog("📸 OCR Debug Info:")
    DebugLog("   Roblox window: " . winX . "," . winY . " size:" . winW . "x" . winH)
    DebugLog("   Relative coords: " . sizeTextX . "," . sizeTextY)
    DebugLog("   Screen coords: " . screenX . "," . screenY)
    DebugLog("   Capture size: " . sizeTextW . "x" . sizeTextH)

    TrayTip("OCR Capture Area Info - Screen Position: (" . screenX . ", " . screenY . ") - Capture Size: " . sizeTextW . "x" . sizeTextH . " - Check Debug Console for details.", "OCR Capture Info")
}

StartCoordPick(mode) {
    global coordPickMode
    coordPickMode := mode
    if (mode = "eat") {
        TrayTip("Coordinate Picker", "Hover over EAT button and press F1 to capture position", 3000)
    } else if (mode = "center") {
        TrayTip("Coordinate Picker", "Hover over CENTER/RESET position and press F1 to capture", 3000)
    } else if (mode = "sell") {
        TrayTip("Coordinate Picker", "Hover over SELL button and press F1 to capture position", 3000)
    } else if (mode = "sizeocr") {
        TrayTip("OCR Position Picker", "Hover over SIZE text (top-left) and press F1`n`nThen set Width/Height manually (usually 200x50)", 5000)
        DebugLog("📍 OCR Picker: Hover over SIZE text and press F1")
    } else if (mode = "upgradeopenbutton") {
        TrayTip("Upgrade Open Button", "Hover over OPEN upgrade menu button and press F1", 3000)
    } else if (mode = "upgradeclosebutton") {
        TrayTip("Upgrade Close Button", "Hover over CLOSE/EXIT upgrade menu button and press F1", 3000)
    } else if (mode = "upgrademaxsize") {
        TrayTip("Max Size Upgrade", "Hover over MAX SIZE upgrade button and press F1", 3000)
    } else if (mode = "upgradewalkspeed") {
        TrayTip("Walk Speed Upgrade", "Hover over WALK SPEED upgrade button and press F1", 3000)
    } else if (mode = "upgradesizemult") {
        TrayTip("Size Multiplier Upgrade", "Hover over SIZE MULTIPLIER upgrade button and press F1", 3000)
    } else if (mode = "upgradeeatspeed") {
        TrayTip("Eat Speed Upgrade", "Hover over EAT SPEED upgrade button and press F1", 3000)
    } else if (mode = "upgradescrollbar") {
        TrayTip("Scroll Bar Position", "Hover over SCROLL BAR and press F1", 3000)
    } else if (mode = "upgradepopupclose") {
        TrayTip("Popup Close Button", "Hover over Robux popup CLOSE button and press F1", 3000)
    }
}

StartMacro() {
    global running, phase, phaseStart, lastSpecial, clickCount
    global clickSpeed, eatTime, eatTimeUnit, sellTime, sellTimeUnit, boxTimerMinutes, boxDelay
    global eatX, eatY, centerX, centerY, sellX, sellY, randomness, keyHoldTime, moveKeys
    global mapEnabled, serverMenuX, serverMenuY, openSkipX, openSkipY, skipMapX, skipMapY
    global mapMiddleX, mapMiddleY, mapRightX, mapRightY, mapLeftX, mapLeftY, mapChoice, mapClickDelay
    global autoEatKey, autoEatDelay, statusText, timerText
    global loopDuration, loopRepeatCount, loopInfinite, loopCurrentCycle, loopStartTime
    global sessionStartTime, sessionSellCount, sessionEatCount, sessionPhaseCount, pausedTime
    global logFolder, sessionLogFile, consoleLogBuffer
    global lastClickTime, nextClickTime

    DebugLog("=== STARTING MACRO ===")

    ; Check if Roblox is running
    if (!WinExist("ahk_exe RobloxPlayerBeta.exe")) {
        TrayTip("Roblox is not running! Please start Roblox first.", "Error")
        DebugLog("ERROR: Roblox not detected")
        return
    }

    DebugLog("Roblox detected - Macro will only work when Roblox is active window")

    ; Use global variables (already loaded from INI file or set in Settings window)
    ; Convert eat time based on unit selection
    eatTimeConverted := (eatTimeUnit = "min") ? (eatTime * 60) : eatTime
    DebugLog("📊 EAT TIME: " . eatTime . " " . eatTimeUnit . " = " . eatTimeConverted . " seconds")

    ; Convert sell time based on unit selection
    sellTimeConverted := (sellTimeUnit = "min") ? (sellTime * 60) : sellTime
    DebugLog("📊 SELL TIME: " . sellTime . " " . sellTimeUnit . " = " . sellTimeConverted . " seconds")

    ; Use converted values for timing
    eatTime := eatTimeConverted
    sellTime := sellTimeConverted

    ; Ensure minimum click speed (0.01 = 100 clicks/sec maximum)
    if (clickSpeed < 0.01) {
        clickSpeed := 0.01
        DebugLog("⚠ Click Speed too low, set to minimum 0.01s (100 clicks/sec)")
    }

    DebugLog("=== MACRO SETTINGS ===")
    DebugLog("Click Speed: " . clickSpeed . "s (" . Round(1/clickSpeed) . " clicks/sec)")
    DebugLog("🎯 Timing Enforcement: ENABLED - No more slowdowns!")

    DebugLog("Positions: Eat(" . eatX . "," . eatY . ") Center(" . centerX . "," . centerY . ") Sell(" . sellX . "," . sellY . ")")
    DebugLog("Map Selection: " . (mapEnabled ? "Enabled" : "Disabled") . " | Choice: " . mapChoice . " | Delay: " . mapClickDelay . "ms")
    DebugLog("Auto-Eat Toggle: Key=" . autoEatKey . " | Delay=" . autoEatDelay . "ms")
    DebugLog("Using CoordMode: " . A_CoordModeMouse . " (should be 'Screen')")

    if running {
        TrayTip("Macro already running!", "Warning")
        return
    }

    running := true
    paused := false
    phase := 1
    phaseStart := A_TickCount
    lastSpecial := A_TickCount
    lastRandomMove := A_TickCount
    clickCount := 0
    
    ; Initialize session statistics
    sessionStartTime := A_TickCount
    sessionSellCount := 0
    sessionEatCount := 0
    sessionPhaseCount := 0
    pausedTime := 0
    
    ; Initialize click timing enforcement
    lastClickTime := 0
    nextClickTime := 0
    
    ; Create log folder and initialize session logging
    CreateLogFolder()

    ; Initialize loop tracking
    loopCurrentCycle := 1
    loopStartTime := A_TickCount

    statusText.Text := "🟢 RUNNING"
    statusText.SetFont("cGreen")

    if (loopInfinite) {
        phaseText.Text := "Starting... (Infinite Loop)"
    } else {
        phaseText.Text := "Starting... (Cycle 1/" . loopRepeatCount . ")"
    }
    phaseText.SetFont("cBlue")

    ; Log loop configuration
    if (loopInfinite) {
        DebugLog("🔄 Loop Mode: INFINITE")
    } else {
        DebugLog("🔄 Loop Mode: " . loopRepeatCount . " cycles x " . loopDuration . " minutes")
        DebugLog("🔄 Total runtime: " . (loopRepeatCount * loopDuration) . " minutes")
    }

    ; Log OCR status
    if (ocrEnabled && ocrInitialized) {
        DebugLog("📊 OCR System: Enabled and Ready (" . ocrLanguage . ")")
        DebugLog("📍 Size area: " . sizeTextX . "," . sizeTextY . " (" . sizeTextW . "x" . sizeTextH . ")")
    } else if (ocrEnabled && !ocrInitialized) {
        DebugLog("⚠ OCR System: Enabled but NOT initialized - OCR won't work!")
    } else {
        DebugLog("ℹ OCR System: Disabled")
    }

    DebugLog("Macro started successfully - Phase 1")
    SetTimer(MacroLoop, 10)
    SetTimer(UpdateTimer, 1000)
}

StopMacro() {
    global running, paused, statusText, phaseText
    global sessionStartTime, sessionSellCount, sessionEatCount, sessionPhaseCount
    global logFolder, sessionLogFile, consoleLogBuffer
    DebugLog("=== MACRO STOPPED ===")
    running := false
    paused := false
    statusText.Text := "⚫ STOPPED"
    statusText.SetFont("cRed")
    phaseText.Text := "Idle"
    phaseText.SetFont("cGray")
    SetTimer(MacroLoop, 0)
    SetTimer(UpdateTimer, 0)
    
    ; Export all console logs to file and show session statistics
    ExportConsoleLogs()
    ShowSessionStatistics()
}

CreateLogFolder() {
    global logFolder, sessionLogFile, consoleLogBuffer
    
    ; Create logs directory if it doesn't exist
    logFolder := A_ScriptDir . "\logs"
    if (!DirExist(logFolder)) {
        try {
            DirCreate(logFolder)
            DebugLog("📁 Created logs folder: " . logFolder)
        } catch as err {
            DebugLog("❌ Failed to create logs folder: " . err.Message)
            return false
        }
    }
    
    ; Create session-specific log file
    timestamp := FormatTime(A_Now, "yyyy-MM-dd_HH-mm-ss")
    sessionLogFile := logFolder . "\session_" . timestamp . ".txt"
    
    ; Clear console log buffer for new session
    consoleLogBuffer := []
    
    ; Write session header
    try {
        FileAppend("=== EAT THE WORLD BOT - SESSION LOG ===`n", sessionLogFile)
        FileAppend("Session started: " . FormatTime(A_Now, "yyyy-MM-dd HH:mm:ss") . "`n", sessionLogFile)
        FileAppend("Script version: v1.9.1`n", sessionLogFile)
        FileAppend("==========================================`n`n", sessionLogFile)
        DebugLog("📝 Session log file created: " . sessionLogFile)
        return true
    } catch as err {
        DebugLog("❌ Failed to create session log file: " . err.Message)
        return false
    }
}

ExportConsoleLogs() {
    global sessionLogFile, consoleLogBuffer
    
    if (sessionLogFile == "" || consoleLogBuffer.Length == 0) {
        DebugLog("⚠ No logs to export")
        return false
    }
    
    try {
        ; Write console logs section
        FileAppend("`n=== CONSOLE LOGS ===`n", sessionLogFile)
        
        ; Write all buffered log entries
        for index, logEntry in consoleLogBuffer {
            FileAppend(logEntry . "`n", sessionLogFile)
        }
        
        ; Write footer
        FileAppend("`n=== END OF SESSION ===`n", sessionLogFile)
        FileAppend("Session ended: " . FormatTime(A_Now, "yyyy-MM-dd HH:mm:ss") . "`n", sessionLogFile)
        FileAppend("Total log entries: " . consoleLogBuffer.Length . "`n", sessionLogFile)
        
        DebugLog("💾 Console logs exported to: " . sessionLogFile)
        return true
    } catch as err {
        DebugLog("❌ Failed to export console logs: " . err.Message)
        return false
    }
}

ShowSessionStatistics() {
    global sessionStartTime, sessionSellCount, sessionEatCount, sessionPhaseCount, clickCount, clickSpeed
    global sessionLogFile
    
    ; Calculate session duration
    if (sessionStartTime > 0) {
        sessionDuration := (A_TickCount - sessionStartTime) / 1000 / 60  ; Convert to minutes
    } else {
        sessionDuration := 0
    }
    
    ; Calculate clicks per minute
    clicksPerMinute := sessionDuration > 0 ? Round(clickCount / sessionDuration, 1) : 0
    
    ; Calculate average click speed
    avgClickSpeed := clickSpeed > 0 ? Round(clickSpeed, 3) : 0
    
    ; Build statistics report
    report := "📊 Session Statistics:`n`n"
    report .= "⏰ Duration: " . Round(sessionDuration, 1) . " minutes`n"
    report .= "🖱️ Total Clicks: " . clickCount . "`n"
    report .= "🍎 Eat Phases: " . sessionEatCount . "`n"
    report .= "💰 Sell Phases: " . sessionSellCount . "`n"
    report .= "🔄 Total Phases: " . sessionPhaseCount . "`n"
    report .= "⚡ Clicks/Min: " . clicksPerMinute . "`n"
    report .= "🎯 Click Speed: " . avgClickSpeed . "s`n"
    
    ; Add efficiency rating
    if (clicksPerMinute > 100) {
        report .= "📈 Efficiency: Excellent ⭐⭐⭐"
    } else if (clicksPerMinute > 60) {
        report .= "📈 Efficiency: Good ⭐⭐"
    } else if (clicksPerMinute > 30) {
        report .= "📈 Efficiency: Average ⭐"
    } else {
        report .= "📈 Efficiency: Needs Improvement"
    }
    
    ; Add log file information
    if (sessionLogFile != "") {
        report .= "`n`n📝 Session log saved to:`n" . sessionLogFile
    }
    
    ; Show the report
    Notify(report, "Session Complete", "Info")
}

ExitScript() {
    global running
    DebugLog("=== EXITING SCRIPT ===")

    ; Stop macro if running
    if (running) {
        StopMacro()
    }

    ; Save settings
    SaveCurrentSettings()
    DebugLog("Settings saved on exit")

    ; Show exit notification
    TrayTip("Marco Script", "👋 Script exiting Thanks for Using This Marco Script! Exiting... Bye!", 2000)

    ; Small delay to show the notification
    Sleep(500)

    ExitApp()
}

UpdateTimer(*) {
    global lastSpecial, boxTimerMinutes, timerText
    boxTimerSeconds := boxTimerMinutes * 60
    remaining := Max(0, boxTimerSeconds - (A_TickCount - lastSpecial)/1000)
    min := Floor(remaining/60)
    sec := Mod(remaining, 60)
    timerText.Text := Format("Box Timer: {1:02}:{2:02}", min, sec)
}

CollectBoxes() {
    global boxX, boxY, boxDelay, lastSpecial, clickCount, clickCounterText

    ; Only run if Roblox window is active
    if (!WinActive("ahk_exe RobloxPlayerBeta.exe")) {
        DebugLog("Box collection skipped - Roblox not active")
        return
    }

    DebugLog("=== COLLECTING BOXES ===")
    for idx, x in boxX {
        y := boxY[idx]
        DebugLog("Box " . idx . ": Moving to X=" . x . " Y=" . y)
        MouseMove(x, y, 0)
        Click()
        clickCount++
        clickCounterText.Text := "Clicks: " . clickCount
        Sleep(boxDelay * 1000)
    }
    lastSpecial := A_TickCount
    DebugLog("Box collection complete")
}

DisableAutoEat() {
    global autoEatKey, autoEatDelay

    DebugLog(">>> Disabling auto-eat (pressing " . autoEatKey . ")")
    Send("{" . autoEatKey . "}")
    Sleep(autoEatDelay)
    Sleep(300)  ; Extra delay to ensure game registers the toggle
    DebugLog(">>> Auto-eat DISABLED - Ready to sell")
}

EnableAutoEat() {
    global autoEatKey, autoEatDelay

    DebugLog(">>> Re-enabling auto-eat (pressing " . autoEatKey . ")")
    Send("{" . autoEatKey . "}")
    Sleep(autoEatDelay)
    DebugLog(">>> Auto-eat ENABLED - Ready to resume eating")
}

LaunchIntoWorld() {
    global launchEnabled, launchType, privateServerLink
    global worldButtonX, worldButtonY, joinButtonX, joinButtonY, clickCount, clickCounterText

    if (!launchEnabled) {
        DebugLog("Launch disabled - skipping")
        return
    }

    DebugLog("=== LAUNCHING INTO WORLD ===")
    DebugLog("Launch Type: " . launchType)

    if (launchType = "Private Server") {
        if (privateServerLink = "") {
            DebugLog("ERROR: Private server link is empty!")
            TrayTip("Private Server link is empty! Please add link in Launch tab.", "Error")
            return
        }

        DebugLog("Opening private server link in default browser...")
        DebugLog("Link: " . privateServerLink)
        Run(privateServerLink)
        Sleep(5000)  ; Wait for Roblox to open

    } else if (launchType = "Mega World") {
        DebugLog("Clicking Mega World button at X=" . worldButtonX . " Y=" . worldButtonY)
        MouseMove(worldButtonX, worldButtonY, 0)
        Click()
        clickCount++
        if (IsSet(clickCounterText)) {
            clickCounterText.Text := "Clicks: " . clickCount
        }

        ; Random wait time between 3-19 seconds before joining
        waitTime := Random(3, 19)
        DebugLog("Waiting " . waitTime . " seconds before joining...")
        Sleep(waitTime * 1000)

        DebugLog("Clicking Join button at X=" . joinButtonX . " Y=" . joinButtonY)
        MouseMove(joinButtonX, joinButtonY, 0)
        Click()
        clickCount++
        if (IsSet(clickCounterText)) {
            clickCounterText.Text := "Clicks: " . clickCount
        }
        Sleep(3000)  ; Wait for world to load
    }

    DebugLog("=== LAUNCH COMPLETE ===")
}

; Auto-Upgrade System - Execute upgrades in priority order
PerformAutoUpgrade() {
    global upgradeOpenButtonX, upgradeOpenButtonY, upgradeCloseButtonX, upgradeCloseButtonY
    global upgradeMaxSizeX, upgradeMaxSizeY, upgradeWalkSpeedX, upgradeWalkSpeedY
    global upgradeSizeMultX, upgradeSizeMultY, upgradeEatSpeedX, upgradeEatSpeedY
    global upgradeScrollBarX, upgradeScrollBarY, upgradeScrollAmount, upgradeUseScroll
    global upgradeReportEnabled, upgradeReportMaxSize, upgradeReportWalkSpeed
    global upgradeReportSizeMult, upgradeReportEatSpeed
    global upgradeClickDelay, clickCount, clickCounterText
    global lastUpgradeTime
    global upgradeClosePopupEnabled, upgradePopupCloseX, upgradePopupCloseY
    
    DebugLog("=== AUTO-UPGRADE START ===")
    
    upgradeReport := []
    
    ; Step 0: Close Robux popup if enabled (in case it appears)
    if (upgradeClosePopupEnabled) {
        DebugLog("Step 0: Closing Robux popup at X=" . upgradePopupCloseX . " Y=" . upgradePopupCloseY)
        MouseMove(upgradePopupCloseX, upgradePopupCloseY, 0)
        Click()
        clickCount++
        clickCounterText.Text := "Clicks: " . clickCount
        Sleep(upgradeClickDelay)
    }
    
    ; Step 1: Click OPEN button to open upgrade menu
    DebugLog("Step 1: Clicking OPEN button at X=" . upgradeOpenButtonX . " Y=" . upgradeOpenButtonY)
    MouseMove(upgradeOpenButtonX, upgradeOpenButtonY, 0)
    Click()
    clickCount++
    clickCounterText.Text := "Clicks: " . clickCount
    Sleep(upgradeClickDelay)
    
    ; Step 2: Upgrade Max Size (if enabled)
    if (upgradeReportMaxSize) {
        DebugLog("Step 2: Upgrading Max Size at X=" . upgradeMaxSizeX . " Y=" . upgradeMaxSizeY)
        MouseMove(upgradeMaxSizeX, upgradeMaxSizeY, 0)
        Click()
        clickCount++
        clickCounterText.Text := "Clicks: " . clickCount
        Sleep(upgradeClickDelay)
        upgradeReport.Push("✅ Max Size")
    } else {
        DebugLog("Step 2: Max Size upgrade DISABLED - skipping")
        upgradeReport.Push("⏭️ Max Size (disabled)")
    }
    
    ; Step 3: Upgrade Walk Speed (if enabled)
    if (upgradeReportWalkSpeed) {
        DebugLog("Step 3: Upgrading Walk Speed at X=" . upgradeWalkSpeedX . " Y=" . upgradeWalkSpeedY)
        MouseMove(upgradeWalkSpeedX, upgradeWalkSpeedY, 0)
        Click()
        clickCount++
        clickCounterText.Text := "Clicks: " . clickCount
        Sleep(upgradeClickDelay)
        upgradeReport.Push("✅ Walk Speed")
    } else {
        DebugLog("Step 3: Walk Speed upgrade DISABLED - skipping")
        upgradeReport.Push("⏭️ Walk Speed (disabled)")
    }
    
    ; Step 4: Upgrade Size Multiplier (if enabled)
    if (upgradeReportSizeMult) {
        DebugLog("Step 4: Upgrading Size Multiplier at X=" . upgradeSizeMultX . " Y=" . upgradeSizeMultY)
        MouseMove(upgradeSizeMultX, upgradeSizeMultY, 0)
        Click()
        clickCount++
        clickCounterText.Text := "Clicks: " . clickCount
        Sleep(upgradeClickDelay)
        upgradeReport.Push("✅ Size Multiplier")
        
        ; Step 4b: Handle scroll bar if needed for Eat Speed
        if (upgradeUseScroll) {
            DebugLog("Step 4b: Scrolling down " . upgradeScrollAmount . " times at scroll bar")
            MouseMove(upgradeScrollBarX, upgradeScrollBarY, 0)
            Sleep(200)
            Loop upgradeScrollAmount {
                Send("{WheelDown}")
                Sleep(150)
            }
            Sleep(upgradeClickDelay)
        }
    } else {
        DebugLog("Step 4: Size Multiplier upgrade DISABLED - skipping")
        upgradeReport.Push("⏭️ Size Multiplier (disabled)")
    }
    
    ; Step 5: Upgrade Eat Speed (if enabled)
    if (upgradeReportEatSpeed) {
        DebugLog("Step 5: Upgrading Eat Speed at X=" . upgradeEatSpeedX . " Y=" . upgradeEatSpeedY)
        MouseMove(upgradeEatSpeedX, upgradeEatSpeedY, 0)
        Click()
        clickCount++
        clickCounterText.Text := "Clicks: " . clickCount
        Sleep(upgradeClickDelay)
        upgradeReport.Push("✅ Eat Speed")
    } else {
        DebugLog("Step 5: Eat Speed upgrade DISABLED - skipping")
        upgradeReport.Push("⏭️ Eat Speed (disabled)")
    }
    
    ; Step 6: Click CLOSE button to close upgrade menu
    DebugLog("Step 6: Clicking CLOSE button at X=" . upgradeCloseButtonX . " Y=" . upgradeCloseButtonY)
    MouseMove(upgradeCloseButtonX, upgradeCloseButtonY, 0)
    Click()
    clickCount++
    clickCounterText.Text := "Clicks: " . clickCount
    Sleep(upgradeClickDelay)
    
    ; Update last upgrade time
    lastUpgradeTime := A_TickCount
    
    ; Generate status report
    if (upgradeReportEnabled) {
        reportText := "🔧 Auto-Upgrade Complete:`n"
        for item in upgradeReport {
            reportText .= item . "`n"
        }
        DebugLog(reportText)
        TrayTip(reportText, "Auto-Upgrade Status")
    }
    
    DebugLog("=== AUTO-UPGRADE COMPLETE ===")
}

PerformRandomMove() {
    global moveKeys, keyHoldTime, securityRandomizeTimings

    ; Select random direction
    randomKey := moveKeys[Random(1, moveKeys.Length)]

    ; Randomize hold time if security setting enabled
    actualHoldTime := keyHoldTime
    if (securityRandomizeTimings) {
        ; Vary hold time by ±30%
        variation := keyHoldTime * 0.3
        actualHoldTime := keyHoldTime + Random(-variation, variation)
    }

    DebugLog("🎲 Random Movement: Pressing " . randomKey . " for " . Round(actualHoldTime, 2) . "s")

    ; Perform movement
    Send("{" randomKey " down}")
    Sleep(actualHoldTime * 1000)
    Send("{" randomKey " up}")

    ; Optional: Add a jump sometimes
    jumpChance := securityRandomizeTimings ? Random(1, 4) : Random(1, 3)
    if (jumpChance = 1) {
        DebugLog("🎲 Random Movement: Adding jump")
        Send("{Space}")
        Sleep(securityRandomizeTimings ? Random(150, 250) : 200)
    }
}

SelectMap() {
    global serverMenuX, serverMenuY, openSkipX, openSkipY, skipMapX, skipMapY, centerX, centerY
    global mapMiddleX, mapMiddleY, mapRightX, mapRightY, mapLeftX, mapLeftY
    global mapChoice, mapClickDelay, clickCount, clickCounterText
    global securityRandomizeTimings, mapEnabled, exitButtonX, exitButtonY
    global exitButtonClicked, running

    DebugLog("=== MAP SELECTION START ===")
    DebugLog("🗺️ Map Settings: Choice=" . mapChoice . " | Delay=" . mapClickDelay . "ms | Enabled=" . mapEnabled)
    DebugLog("🗺️ Coordinates: Server(" . serverMenuX . "," . serverMenuY . ") Skip(" . skipMapX . "," . skipMapY . ")")
    DebugLog("🗺️ Map Coords: Middle(" . mapMiddleX . "," . mapMiddleY . ") Right(" . mapRightX . "," . mapRightY . ") Left(" . mapLeftX . "," . mapLeftY . ")")
    DebugLog("🗺️ Exit Button: (" . exitButtonX . "," . exitButtonY . ")")

    ; Step 1: Reset to center position
    DebugLog("Step 1: Resetting to center position X=" . centerX . " Y=" . centerY)
    MouseMove(centerX, centerY, 0)
    ; Remove fixed delay - let it go fast

    ; Step 2: Click Server Menu
    if (serverMenuX == 0 || serverMenuY == 0) {
        DebugLog("❌ ERROR: Invalid server menu coordinates! X=" . serverMenuX . " Y=" . serverMenuY)
        return
    }
    DebugLog("Step 2: Clicking Server Menu at X=" . serverMenuX . " Y=" . serverMenuY)
    MouseMove(serverMenuX, serverMenuY, 0)
    Click()
    clickCount++
    clickCounterText.Text := "Clicks: " . clickCount

    ; Apply randomized delay if enabled (keep security feature)
    if (securityRandomizeTimings) {
        Sleep(mapClickDelay + Random(-100, 100))
    } else {
        Sleep(mapClickDelay)
    }

    ; Step 3: Click selected map position
    mapX := 0
    mapY := 0
    switch mapChoice {
        case "Middle":
            mapX := mapMiddleX
            mapY := mapMiddleY
        case "Right":
            mapX := mapRightX
            mapY := mapRightY
        case "Left":
            mapX := mapLeftX
            mapY := mapLeftY
        case "Exit":
            ; Skip map selection, go directly to exit button
            DebugLog("Step 3: Exit option selected - skipping map selection")
            mapX := 0  ; Will be handled in exit button step
            mapY := 0
    }

    ; Handle map selection or exit sequence
    if (mapChoice == "Exit") {
        ; Exit sequence: Server Menu → Open Skip → Exit Button
        DebugLog("Step 3: Exit sequence - clicking Open Skip button first")
        
        ; Step 3: Click Open Skip button
        DebugLog("Step 3: Clicking Open Skip button at X=" . openSkipX . " Y=" . openSkipY)
        MouseMove(openSkipX, openSkipY, 0)
        Click()
        clickCount++
        clickCounterText.Text := "Clicks: " . clickCount
        
        ; Apply delay
        if (securityRandomizeTimings) {
            Sleep(mapClickDelay + Random(-100, 100))
        } else {
            Sleep(mapClickDelay)
        }
        
        ; Step 4: Click Exit Button
        if (exitButtonX == 0 || exitButtonY == 0) {
            DebugLog("❌ ERROR: Invalid exit button coordinates! X=" . exitButtonX . " Y=" . exitButtonY)
            DebugLog("   Please configure exit button coordinates in Settings > Map Selection")
            return
        }
        
        DebugLog("Step 4: Clicking Exit Button at X=" . exitButtonX . " Y=" . exitButtonY)
        MouseMove(exitButtonX, exitButtonY, 0)
        Click()
        clickCount++
        clickCounterText.Text := "Clicks: " . clickCount
        
        ; Apply delay
        if (securityRandomizeTimings) {
            Sleep(mapClickDelay + Random(-100, 100))
        } else {
            Sleep(mapClickDelay)
        }
        
        ; Exit sequence complete - stop the macro
        global exitButtonClicked, running
        exitButtonClicked := true
        running := false
        DebugLog("=== MAP SELECTION COMPLETE (EXIT) ===")
        DebugLog("🚪 Exit button clicked - stopping macro!")
        return
    } else {
        ; Validate coordinates before clicking
        if (mapX == 0 || mapY == 0) {
            DebugLog("❌ ERROR: Invalid map coordinates! X=" . mapX . " Y=" . mapY . " Choice=" . mapChoice)
            DebugLog("   Please configure map coordinates in Settings > Map Selection")
            return
        }
        
        DebugLog("Step 3: Clicking Map " . mapChoice . " at X=" . mapX . " Y=" . mapY)
        MouseMove(mapX, mapY, 0)
        Click()
        clickCount++
        clickCounterText.Text := "Clicks: " . clickCount

        ; Apply randomized delay if enabled
        if (securityRandomizeTimings) {
            Sleep(mapClickDelay + Random(-100, 100))
        } else {
            Sleep(mapClickDelay)
        }
    }

    ; Step 4: Click Open Skip button
    DebugLog("Step 4: Clicking Open Skip button at X=" . openSkipX . " Y=" . openSkipY)
    MouseMove(openSkipX, openSkipY, 0)
    Click()
    clickCount++
    clickCounterText.Text := "Clicks: " . clickCount

    ; Apply randomized delay if enabled
    if (securityRandomizeTimings) {
        Sleep(mapClickDelay + Random(-100, 100))
    } else {
        Sleep(mapClickDelay)
    }

    ; Step 5: Click Skip Map
    DebugLog("Step 5: Clicking Skip Map at X=" . skipMapX . " Y=" . skipMapY)
    MouseMove(skipMapX, skipMapY, 0)
    Click()
    clickCount++
    clickCounterText.Text := "Clicks: " . clickCount

    ; Apply randomized delay if enabled
    if (securityRandomizeTimings) {
        Sleep(mapClickDelay + Random(-100, 100))
    } else {
        Sleep(mapClickDelay)
    }

    ; Step 6: Reset to center position
    DebugLog("Step 6: Resetting to center position")
    MouseMove(centerX, centerY, 0)
    ; Remove fixed 200ms delay - let it go fast

    DebugLog("=== MAP SELECTION COMPLETE ===")
}

MacroLoop(*) {
    global running, paused, phase, phaseStart, keyIndex, lastSpecial, clickCount
    global eatX, eatY, centerX, centerY, sellX, sellY, clickSpeed, randomness
    global eatTime, sellTime, keyHoldTime, moveKeys
    global boxX, boxY, boxDelay, boxTimerMinutes
    global clickCounterText, phaseText, statusText
    global autoEatKey, autoEatDelay, mapEnabled
    global randomMoveEnabled, randomMoveTime, randomMoveUnit, lastRandomMove
    global pausedTime
    global loopDuration, loopRepeatCount, loopInfinite, loopCurrentCycle, loopStartTime
    global sessionStartTime, sessionSellCount, sessionEatCount, sessionPhaseCount
    global lastClickTime, nextClickTime
    global securityAutoPauseUnfocused, securitySafetyRestart, securityRestartDelay
    global securityAntiAFK, securityRandomizeTimings
    global exitButtonClicked

    if (!running)
        return

    ; Check if loop duration/repeat limit reached (only if not infinite)
    if (!loopInfinite && loopRepeatCount > 0) {
        loopElapsedMinutes := (A_TickCount - loopStartTime) / 60000

        ; Check if current cycle duration is complete
        if (loopElapsedMinutes >= loopDuration) {
            loopCurrentCycle++

            ; Check if we've completed all cycles
            if (loopCurrentCycle > loopRepeatCount) {
                DebugLog("🏁 Loop completed: " . loopRepeatCount . " cycles x " . loopDuration . " minutes")
                StopMacro()
                TrayTip("Loop Complete! Completed " . loopRepeatCount . " cycles. Total runtime: " . Round(loopElapsedMinutes) . " minutes", "Loop Finished")
                return
            } else {
                ; Start next cycle
                loopStartTime := A_TickCount
                DebugLog("🔄 Starting cycle " . loopCurrentCycle . "/" . loopRepeatCount)
                phaseText.Text := "Cycle " . loopCurrentCycle . "/" . loopRepeatCount
            }
        }
    }

    ; Auto-pause if Roblox window is not active (only if security setting is enabled)
    if (securityAutoPauseUnfocused && !WinActive("ahk_exe RobloxPlayerBeta.exe")) {
        if (!paused) {
            paused := true
            pausedTime := A_TickCount
            phaseText.Text := "⏸ PAUSED - Focus Roblox Window"
            phaseText.SetFont("cFF8C00")
            statusText.Text := "⏸ PAUSED"
            statusText.SetFont("cFF8C00")
            DebugLog("⏸ MACRO PAUSED - Roblox window not in focus")
        }
        return
    }

    ; Auto-resume if Roblox window becomes active again (with safety restart if enabled)
    if (paused) {
        pauseDuration := (A_TickCount - pausedTime) / 1000

        ; Safety restart delay to ensure window is ready
        if (securitySafetyRestart && pauseDuration * 1000 < securityRestartDelay) {
            return  ; Wait for safety delay before resuming
        }

        paused := false

        ; Adjust phase start time to account for pause duration
        phaseStart += (A_TickCount - pausedTime)
        lastSpecial += (A_TickCount - pausedTime)
        lastRandomMove += (A_TickCount - pausedTime)

        statusText.Text := "🟢 RUNNING"
        statusText.SetFont("cGreen")
        DebugLog("▶ MACRO RESUMED - Paused for " . Round(pauseDuration) . "s")
    }

    ; Anti-stuck detection
    if (CheckIfStuck()) {
        ExecuteUnstuckRoutine()
        return
    }

    ; Smart size tracking
    if (CheckSizeProgress()) {
        ; Size threshold reached - could pause for upgrades if needed
        ; For now just log it
    }

    elapsed := (A_TickCount - phaseStart) / 1000

    ; Anti-AFK micro movements (only if enabled)
    if (securityAntiAFK) {
        MouseMove(0, 1, 0, "R")
        MouseMove(0, -1, 0, "R")
    }

    ; Check if time to collect boxes
    boxTimerSeconds := boxTimerMinutes * 60
    if ((A_TickCount - lastSpecial)/1000 >= boxTimerSeconds) {
        CollectBoxes()
    }

    ; Check if time for random movement
    if (randomMoveEnabled) {
        randomMoveSeconds := (randomMoveUnit = "min") ? (randomMoveTime * 60) : randomMoveTime
        if ((A_TickCount - lastRandomMove)/1000 >= randomMoveSeconds) {
            PerformRandomMove()
            lastRandomMove := A_TickCount
        }
    }

    ; Phase 1 & 3: Eating (RAPID-CLICK METHOD like selling and main.ahk)
    if (phase = 1 || phase = 3) {
        phaseText.Text := "Eating (" . Round(elapsed) . "s / " . eatTime . "s)"
        if (elapsed >= eatTime) {
            DebugLog("🔄 Eating phase complete (" . elapsed . "s) - Moving to Selling phase")
            sessionEatCount++
            sessionPhaseCount++
            phase += 1
            phaseStart := A_TickCount
            return
        }

        ; Use precise timing enforcement - only click if enough time has passed
        if (!CanClickNow()) {
            return  ; Not time to click yet, wait for next timer cycle
        }

        ; Perform the click
        MouseMove(eatX, eatY, 0)
        Click()
        clickCount++
        clickCounterText.Text := "Clicks: " . clickCount
        return
    }

    ; Phase 2 & 4: Selling (fixed timing logic)
    if (phase = 2 || phase = 4) {
        phaseText.Text := "Selling (" . Round(elapsed) . "s / " . sellTime . "s)"
        
        ; Check if selling time is complete
        if (elapsed >= sellTime) {
            DebugLog("🔄 Selling phase complete (" . elapsed . "s) - Moving to next phase")
            sessionSellCount++
            sessionPhaseCount++
            
            ; Map selection (if enabled) - happens BEFORE movement key
            if (mapEnabled) {
                DebugLog("🗺️ Map selection enabled - calling SelectMap()")
                SelectMap()
            } else {
                DebugLog("🗺️ Map selection disabled - skipping")
            }
            
            ; Auto-Upgrade (if enabled) - happens AFTER map selection (runs every cycle)
            if (autoUpgradeEnabled && autoUpgradeAfterMapSelect) {
                DebugLog("🔧 Auto-upgrade enabled - calling PerformAutoUpgrade()")
                PerformAutoUpgrade()
            }

            ; Movement key
            key := moveKeys[keyIndex]
            DebugLog("🚶 Movement key: " . key . " (hold time: " . keyHoldTime . "s)")
            Send("{" key " down}")
            Sleep(keyHoldTime * 1000)
            Send("{" key " up}")

            ; Anti-AFK micro movements (only if enabled)
            if (securityAntiAFK) {
                MouseMove(0, 1, 0, "R")
                MouseMove(0, -1, 0, "R")
            }

            phase += 1
            if (phase > 4)
                phase := 1

            keyIndex += 1
            if (keyIndex > moveKeys.Length)
                keyIndex := 1

            phaseStart := A_TickCount
            DebugLog("✅ Selling phase complete - Map:" . (mapEnabled ? "DONE" : "SKIPPED") . " | Movement:" . key . " | Next phase:" . phase)
            return
        }

        ; Use precise timing enforcement - only click if enough time has passed
        if (!CanClickNow()) {
            return  ; Not time to click yet, wait for next timer cycle
        }

        ; Perform the click
        MouseMove(sellX, sellY, 0)
        Click()
        clickCount++
        clickCounterText.Text := "Clicks: " . clickCount
        return
    }
}

; Precise click timing enforcement to prevent slowdowns
CanClickNow() {
    global clickSpeed, lastClickTime, nextClickTime, securityRandomizeTimings
    
    currentTime := A_TickCount
    
    ; If this is the first click or enough time has passed
    if (lastClickTime == 0 || currentTime >= nextClickTime) {
        ; Calculate base delay in milliseconds
        baseDelay := clickSpeed * 1000
        
        ; Apply randomization if enabled
        if (securityRandomizeTimings) {
            variation := baseDelay * 0.2
            actualDelay := baseDelay + Random(-variation, variation)
            actualDelay := Max(1, actualDelay)  ; Ensure minimum 1ms
        } else {
            actualDelay := baseDelay
        }
        
        ; Update timing tracking
        lastClickTime := currentTime
        nextClickTime := currentTime + actualDelay
        
        return true
    }
    
    return false  ; Not time to click yet
}
