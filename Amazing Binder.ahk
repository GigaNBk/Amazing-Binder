; ============================================================================
;  Amazing Binder — RP-биндер для AMAZING ONLINE (CRMP)
;  AutoHotkey v2.0 + встроенный WebView2 (HTML/CSS/JS лежит в конце этого файла)
;
;  Insert  — показать / скрыть оверлей
;  F2      — продолжить отыгровку после <pause>
;  F12     — экстренная остановка отыгровки
;
;  Настройки сохраняются в settings.json рядом со скриптом.
;  Ошибки COM/WebView пишутся в binder-error.log рядом со скриптом.
;  Запускайте как .ahk (HTML читается из самого файла скрипта).
; ============================================================================
#Requires AutoHotkey v2.0
#SingleInstance Force
#Warn VarUnset, Off
Persistent(true)
SetWorkingDir(A_ScriptDir)
DetectHiddenWindows(true)
SetKeyDelay(25, 25)
CoordMode("Mouse", "Screen")

; Игре обычно нужны права администратора, чтобы принимать нажатия от скрипта.
global REQUIRE_ADMIN := false        ; true — запускаться от администратора (нужно, если сама игра запущена от администратора)
if REQUIRE_ADMIN && !A_IsAdmin {
    try Run(A_IsCompiled ? '*RunAs "' A_ScriptFullPath '"' : '*RunAs "' A_AhkPath '" "' A_ScriptFullPath '"')
    ExitApp()
}

global APP_NAME := "Amazing Binder"
global APP_VERSION := "1.8.6"
global DATA_DIR := A_MyDocuments "\AmazingBinder"       ; все настройки хранятся в папке «Документы»
global SETTINGS_FILE := DATA_DIR "\settings.json"      ; старый путь (до профилей)
global PROFILES_FILE := DATA_DIR "\profiles.json"
global NOTES_FILE := DATA_DIR "\notes.json"
global ActiveProfile := "default"
global LOG_FILE := A_ScriptDir "\binder-error.log"
global TUTORIAL_DIAG_DIR := A_ScriptDir "\TutorialDiagnostics"
global TUTORIAL_DIAG_FILE := ""
global MIN_W := 940, MIN_H := 600
global Cfg := {chatKey: "F6", strict: true, defDelay: 3000, openWait: 180, gameExe: ""
    , keyToggle: "Insert", keyResume: "F2", keyStop: "F12", sound: true, soundFile: "", confirmVars: true, keySecPrev: "PgUp", keySecNext: "PgDn"}
global BindData := Map()             ; id отыгровки -> {name, text}
global Registered := Map()           ; зарегистрированные горячие клавиши
global TypingKeys := []
global OverlayOn := false, Fading := false, Typing := false, IdModalOn := false
global OnboardingRequired := false
global TutorialSessionActive := false
global Running := false, Paused := false, CancelFlag := false, ResumeFlag := false
global PrevWin := 0
global WV := {env: 0, ctrl: 0, core: 0}
global Keep := []                    ; держим COM-обработчики живыми
global Attempt := 0                  ; номер попытки создания WebView2
global HostG := 0, HostHwnd := 0     ; запасное окно-хозяин для WebView2
global USE_REGION := true            ; false — обычное окно с заголовком (без «вырезания» рамки и без «поверх всех окон»): для проверки отрисовки
global USE_CLIPCHILDREN := true      ; false — не ставить стиль WS_CLIPCHILDREN
global USE_NOCAP := false            ; true — убрать заголовок окна после создания WebView2
global RenderMode := 1, RenderState := "test", RenderArgs := "--disable-gpu", RENDER_MODES := 7
global RENDER_INI := DATA_DIR "\render-mode2.ini"
global StrictQI := true, HostMode := "main"
global FrameL := 0, FrameT := 0       ; смещение клиентской области внутри окна (заголовок и рамка скрыты регионом)
global SeenIid := Map()
global SpecialKeys := Map()          ; назначенные служебные клавиши (показ окна, продолжить, стоп)
global ClickWav := 0                 ; встроенный звук нажатия (в памяти)
global Vars := Map()                 ; сохранённые значения переменных {звание} и т. п.
Vars.CaseSense := false
global BindList := []                ; бинды в порядке интерфейса (для оверлея биндов)
global OvCfg := {enabled: false, always: false, fsKey: 12, fsName: 13, font: "Segoe UI", gap: 6, opacity: 90
    , showAll: true, onlyCur: false, cur: "", sections: Map(), x: -1, y: -1
    , anchor: "br", dx: 0, dy: 0, layout: "column", size: "M", keyStyle: "badge", backdrop: "none", heads: false, secKeys: true
    , colKey: "F2F3F5", colName: "F2F3F5", colBadge: "2B2E35", colHead: "B8A4FF", colPanel: "16181D"}
global OvGui := 0, OvGeom := {x: 0, y: 0, w: 0, h: 0}, OvVisible := false, OvEditing := false, OvPanel := 0, OvOld := {x: -1, y: -1, dx: 0, dy: 0}
global OvCapsules := []              ; отдельные окна-подложки: одна скруглённая капсула на каждый бинд
global OvSig := ""                   ; «подпись» оверлея: перерисовываем только при изменениях
global PageHtml := ""
global G := 0, Hud := 0
global WinRect := {x: 0, y: 0, w: 0, h: 0}
global DragS := 0, RS := 0
global HotCond := IsBindActive
global TypCond := IsTypingActive

Main()

Main() {
    MigrateData()
    MigrateProfiles()
    LogLine("Amazing Binder v" APP_VERSION " запущен, профиль: " ActiveProfile)
    LoadRenderMode()
    InitTray()
    InitGui()
    InitHud()
    ApplySpecialKeys()
    OnMessage(0x201, OvLButtonDown)
    SetTimer(OvTick, 400)
    StartWebView()
}

; ---------------------------------------------------------------------------
;  Горячие клавиши верхнего уровня
; ---------------------------------------------------------------------------

^+F10:: ResetRender()           ; заново подобрать режим отрисовки

~Enter:: ClearTyping()
~NumpadEnter:: ClearTyping()
~Esc:: ClearTyping()


;  Настройки хранятся в Документах. Файлы из папки скрипта переносятся туда.
MigrateData() {
    try DirCreate(DATA_DIR)
    for name in ["settings.json", "render-mode2.ini"] {
        old := A_ScriptDir "\" name
        dest := DATA_DIR "\" name
        if !FileExist(old)
            continue
        try {
            if FileExist(dest) {
                ; в Документах уже есть свои настройки: старый файл сохраняем как резервную копию
                DirCreate(DATA_DIR "\backup")
                FileMove(old, DATA_DIR "\backup\" FormatTime(, "yyyyMMdd-HHmmss") "-" name, 1)
                LogLine("перенос: " name " уже есть в Документах, старый файл убран в backup")
            } else {
                FileMove(old, dest)
                LogLine("перенос: " name " перемещён в " DATA_DIR)
            }
        } catch as e {
            LogErr(e, "migrate " name)
        }
    }
}

; ---------------------------------------------------------------------------
;  Служебные клавиши: показать окно / продолжить паузу / остановить отыгровку
; ---------------------------------------------------------------------------
CondRunning(*) {
    return Running
}

CondPaused(*) {
    return Paused
}

ToggleOverlayHk(*) {
    ToggleOverlay()
}

CtxFor(name) {
    if name = "stop"
        return CondRunning
    if name = "resume"
        return CondPaused
    if name = "secPrev" || name = "secNext"
        return CondSec
    return 0
}

ApplySpecialKeys() {
    global SpecialKeys
    want := Map("toggle", Cfg.keyToggle, "resume", Cfg.keyResume, "stop", Cfg.keyStop, "secPrev", Cfg.keySecPrev, "secNext", Cfg.keySecNext)
    same := (SpecialKeys.Count = want.Count)
    if same
        for name, hk in want
            if !SpecialKeys.Has(name) || SpecialKeys[name] != hk
                same := false
    if same
        return
    for name, hk in SpecialKeys {
        ctx := CtxFor(name)
        if ctx
            HotIf(ctx)
        else
            HotIf()
        for k in ExpandKey(hk)
            try Hotkey("$" k, "Off")
    }
    SpecialKeys := Map()
    fns := Map("toggle", ToggleOverlayHk, "resume", ResumeRun, "stop", StopRun, "secPrev", OvPrevSec, "secNext", OvNextSec)
    for name, hk in want {
        ctx := CtxFor(name)
        if ctx
            HotIf(ctx)
        else
            HotIf()
        for k in ExpandKey(hk) {
            try
                Hotkey("$" k, fns[name], "On")
            catch as e
                LogErr(e, "special key " name " " k)
        }
        SpecialKeys[name] := hk
    }
    HotIf()
}

PrettyHk(hk) {
    mods := ""
    while hk != "" && StrLen(hk) > 1 && InStr("^!+#", SubStr(hk, 1, 1)) {
        c := SubStr(hk, 1, 1)
        mods .= (c = "^" ? "Ctrl+" : c = "!" ? "Alt+" : c = "+" ? "Shift+" : "Win+")
        hk := SubStr(hk, 2)
    }
    return mods hk
}

; ---------------------------------------------------------------------------
;  Звук нажатий кнопок интерфейса
; ---------------------------------------------------------------------------
PlayClick(force := false, file := "*") {
    global ClickWav
    static n := 0
    if !force && !Cfg.sound
        return
    if file = "*"
        file := Cfg.soundFile
    if file != "" && !FileExist(file) {
        LogLine("звук: файл не найден, используется встроенный: " file)
        file := ""
    }
    if file != "" {
        ok := DllCall("winmm\PlaySoundW", "wstr", file, "ptr", 0, "uint", 0x20003, "int")   ; SND_FILENAME | SND_ASYNC | SND_NODEFAULT
        err := A_LastError
    } else {
        if !IsObject(ClickWav)
            ClickWav := MakeClickWav()
        ok := DllCall("winmm\PlaySoundW", "ptr", ClickWav.Ptr, "ptr", 0, "uint", 0x7, "int")  ; SND_MEMORY | SND_ASYNC | SND_NODEFAULT
        err := A_LastError
    }
    if n < 25 {
        n += 1
        LogLine("click(winmm): sound=" (file != "" ? file : "builtin") " hr=" ok " err=" err)
    }
}

; Короткий «щелчок» собираем прямо в памяти (WAV 16 бит, 22050 Гц, ~32 мс)
MakeClickWav() {
    rate := 22050
    n := 700
    dataSize := n * 2
    b := Buffer(44 + dataSize, 0)
    NumPut("UInt", 0x46464952, "UInt", 36 + dataSize, "UInt", 0x45564157, "UInt", 0x20746D66, "UInt", 16, b, 0)
    NumPut("UShort", 1, "UShort", 1, "UInt", rate, "UInt", rate * 2, "UShort", 2, "UShort", 16, "UInt", 0x61746164, "UInt", dataSize, b, 20)
    Loop n {
        t := (A_Index - 1) / rate
        v := Sin(6.2831853 * 2200 * t) * 9500 * Exp(-t * 170) + Sin(6.2831853 * 900 * t) * 5000 * Exp(-t * 110)
        NumPut("Short", Round(v), b, 44 + (A_Index - 1) * 2)
    }
    return b
}

PickWav() {
    try G.Opt("+OwnDialogs")
    f := FileSelect(3, A_MyDocuments, "Выберите звук нажатия кнопок (WAV)", "Звук WAV (*.wav)")
    if f = ""
        return
    if !RegExMatch(f, "i)\.wav$") {
        PostJS("toast", "Нужен файл в формате .wav")
        return
    }
    path := f
    try {
        dir := DATA_DIR "\sounds"
        DirCreate(dir)
        SplitPath(f, &nm)
        dest := dir "\" nm
        if dest != f
            FileCopy(f, dest, 1)
        path := dest
    } catch as e {
        LogErr(e, "wav-copy")
    }
    PostJS("wavpicked", path)                 ; в настройки попадёт только после «Сохранить настройки»
    SendWav(path)                             ; страница сама проиграет звук (WebAudio)
}

; ---------------------------------------------------------------------------
;  Автоподбор режима отрисовки WebView2: если интерфейс на экране пустой, скрипт
;  сам пробует следующий режим (перезапуская себя) и запоминает рабочий.
; ---------------------------------------------------------------------------
LoadRenderMode() {
    global RenderMode, RenderState, RenderArgs, USE_REGION, USE_NOCAP, USE_CLIPCHILDREN
    ; [скрыть рамку регионом, убрать заголовок, WS_CLIPCHILDREN, флаги браузера]
    ; Окно НИКОГДА не делаем «поверх всех окон»: с этим стилем WebView2 не рисует.
    modes := [[true, false, true, "--disable-gpu"]
        , [false, true, true, "--disable-gpu"]
        , [false, false, true, "--disable-gpu"]
        , [false, false, false, ""]
        , [true, false, false, ""]
        , [false, false, true, "--disable-gpu --disable-direct-composition"]
        , [false, false, false, "--disable-gpu --disable-gpu-compositing --use-angle=swiftshader"]]
    try RenderMode := Integer(IniRead(RENDER_INI, "render", "mode", 1))
    catch
        RenderMode := 1
    RenderState := IniRead(RENDER_INI, "render", "state", "test")
    if RenderMode < 1 || RenderMode > RENDER_MODES
        RenderMode := 1
    m := modes[RenderMode]
    USE_REGION := m[1]
    USE_NOCAP := m[2]
    USE_CLIPCHILDREN := m[3]
    RenderArgs := m[4]
    LogLine("режим отрисовки " RenderMode "/" RENDER_MODES ", состояние=" RenderState ", region=" USE_REGION ", nocap=" USE_NOCAP ", clip=" USE_CLIPCHILDREN ", args=" RenderArgs)
}

ResetRender() {
    IniWrite(1, RENDER_INI, "render", "mode")
    IniWrite("test", RENDER_INI, "render", "state")
    Reload()
}

AutoRenderTest() {
    TrayTip("Проверяю отрисовку интерфейса (режим " RenderMode " из " RENDER_MODES ")...", APP_NAME)
    ShowOverlay()
    SetTimer(VerifyRender, -2800)
}

VerifyRender() {
    global OnboardingRequired
    static tries := 0
    if !OverlayOn && tries < 3 {
        tries += 1
        LogLine("проверка отрисовки: окно ещё не показано, повтор " tries)
        ShowOverlay()
        SetTimer(VerifyRender, -2800)
        return
    }
    n := CountScreenColors()
    LogLine("проверка отрисовки: режим " RenderMode ", различных цветов в окне = " n)
    if n >= 4 {
        IniWrite("ok", RENDER_INI, "render", "state")
        LogLine("отрисовка работает, режим " RenderMode " сохранён")
        if !OnboardingRequired {
            HideOverlay()
            TrayTip("Интерфейс работает. Нажмите " PrettyHk(Cfg.keyToggle) ", чтобы открыть окно.", APP_NAME)
        } else {
            LogLine("первичное обучение активно: окно оставлено открытым")
        }
        return
    }
    if RenderMode >= RENDER_MODES {
        IniWrite(1, RENDER_INI, "render", "mode")
        IniWrite("failed", RENDER_INI, "render", "state")
        LogLine("ни один режим отрисовки не дал картинку")
        MsgBox("Ни один из режимов отрисовки WebView2 не показал интерфейс.`nПришлите файл журнала: " LOG_FILE, APP_NAME, "Iconx")
        return
    }
    IniWrite(RenderMode + 1, RENDER_INI, "render", "mode")
    IniWrite("test", RENDER_INI, "render", "state")
    Reload()
}

; Сколько разных цветов реально видно на экране в области окна (пустое окно — 1-2 цвета)
CountScreenColors() {
    pt := Buffer(8, 0)
    DllCall("user32\ClientToScreen", "ptr", G.Hwnd, "ptr", pt)
    sx := NumGet(pt, 0, "int")
    sy := NumGet(pt, 4, "int")
    G.GetClientPos(, , &cw, &ch)
    hdc := DllCall("user32\GetDC", "ptr", 0, "ptr")
    seen := Map()
    Loop 24 {
        yy := sy + Round(ch * (A_Index - 0.5) / 24)
        Loop 36 {
            xx := sx + Round(cw * (A_Index - 0.5) / 36)
            seen[DllCall("gdi32\GetPixel", "ptr", hdc, "int", xx, "int", yy, "uint")] := 1
        }
    }
    DllCall("user32\ReleaseDC", "ptr", 0, "ptr", hdc)
    return seen.Count
}

; ---------------------------------------------------------------------------
;  Трей
; ---------------------------------------------------------------------------
InitTray() {
    A_IconTip := APP_NAME " v" APP_VERSION
    m := A_TrayMenu
    m.Delete()
    m.Add("Показать / скрыть", (*) => ToggleOverlay())
    m.Add("Папка с настройками", (*) => Run(DATA_DIR))
    m.Add()
    m.Add("Выход", (*) => ExitApp())
}

LogErr(e, ctx := "") {
    try FileAppend(FormatTime(, "yyyy-MM-dd HH:mm:ss") " [" ctx "] " e.Message " (" e.What ", строка " e.Line ")`n", LOG_FILE, "UTF-8")
}

; ---------------------------------------------------------------------------
;  Главное окно (оверлей)
; ---------------------------------------------------------------------------
InitGui() {
    global G, WinRect
    dpi := A_ScreenDPI / 96
    w := Min(Round(1180 * dpi), Round(A_ScreenWidth * 0.94))
    h := Min(Round(760 * dpi), Round(A_ScreenHeight * 0.92))
    WinRect := {x: (A_ScreenWidth - w) // 2, y: (A_ScreenHeight - h) // 2, w: w, h: h}
    G := Gui("-DPIScale" (USE_CLIPCHILDREN ? " +0x2000000" : ""), APP_NAME)   ; WS_CLIPCHILDREN: родитель не перекрашивает WebView        ; обычное окно: WebView2 не принимает окно с оверлейными стилями
    G.BackColor := "141519"
    G.OnEvent("Size", OnGuiSize)
    G.OnEvent("Close", (*) => HideOverlay())
    G.Move(WinRect.x, WinRect.y, WinRect.w, WinRect.h)
}

; После создания WebView2 по возможности прячем заголовок окна (способ зависит от режима отрисовки).
ConvertToOverlay() {
    if USE_NOCAP {
        G.Opt("-Caption")
        DwmRound(G.Hwnd)
    }
    if USE_REGION
        ClipWindowFrame()
}

ClipWindowFrame() {
    global FrameL, FrameT
    if !G || !USE_REGION
        return
    winRc := Buffer(16, 0)
    cliRc := Buffer(16, 0)
    pt := Buffer(8, 0)
    DllCall("user32\GetWindowRect", "ptr", G.Hwnd, "ptr", winRc)
    DllCall("user32\GetClientRect", "ptr", G.Hwnd, "ptr", cliRc)
    DllCall("user32\ClientToScreen", "ptr", G.Hwnd, "ptr", pt)
    l := NumGet(pt, 0, "int") - NumGet(winRc, 0, "int")
    t := NumGet(pt, 4, "int") - NumGet(winRc, 4, "int")
    r := l + NumGet(cliRc, 8, "int")
    b := t + NumGet(cliRc, 12, "int")
    if r <= l || b <= t
        return
    FrameL := l
    FrameT := t
    rgn := DllCall("gdi32\CreateRoundRectRgn", "int", l, "int", t, "int", r + 1, "int", b + 1, "int", 14, "int", 14, "ptr")
    DllCall("user32\SetWindowRgn", "ptr", G.Hwnd, "ptr", rgn, "int", true)
}

OnGuiSize(gObj, minMax, w, h) {
    if minMax = -1
        return
    WV_Resize()
    ClipWindowFrame()
}

DwmRound(hwnd) {
    if VerCompare(A_OSVersion, "10.0.22000") < 0
        return
    pref := 2                        ; DWMWCP_ROUND
    border := 0x3A2F2B               ; #2B2F3A (BGR)
    try DllCall("dwmapi\DwmSetWindowAttribute", "ptr", hwnd, "int", 33, "int*", pref, "int", 4)
    try DllCall("dwmapi\DwmSetWindowAttribute", "ptr", hwnd, "int", 34, "int*", border, "int", 4)
}

ApplyRound(hwnd, w, h, r) {
    if VerCompare(A_OSVersion, "10.0.22000") >= 0
        return                       ; Windows 11 скругляет окно сам
    rgn := DllCall("gdi32\CreateRoundRectRgn", "int", 0, "int", 0, "int", w + 1, "int", h + 1, "int", r, "int", r, "ptr")
    DllCall("user32\SetWindowRgn", "ptr", hwnd, "ptr", rgn, "int", true)
}

FadeWin(hwnd, from, to, steps := 8, delay := 12) {
    Loop steps {
        v := Round(from + (to - from) * A_Index / steps)
        WinSetTransparent(v, "ahk_id " hwnd)
        Sleep(delay)
    }
}

ToggleOverlay() {
    global OnboardingRequired, TutorialSessionActive
    if OnboardingRequired || TutorialSessionActive
        return
    if IdModalOn || Fading
        return
    if OverlayOn
        HideOverlay()
    else
        ShowOverlay()
}

ShowOverlay() {
    global OverlayOn, PrevWin, Fading
    if OverlayOn || Fading
        return
    if !WV.ctrl {
        TrayTip("Интерфейс ещё загружается, попробуйте через пару секунд.", APP_NAME)
        return
    }
    Fading := true
    OverlayOn := true
    hw := WinExist("A")
    if hw && hw != G.Hwnd
        PrevWin := hw
    ; отпускаем движение персонажа, чтобы он не «залип» при открытии окна
    SendEvent("{w up}{a up}{s up}{d up}{Space up}{LShift up}{LCtrl up}")
    DllCall("user32\ClipCursor", "ptr", 0)
    G.Show("x" WinRect.x " y" WinRect.y " w" WinRect.w " h" WinRect.h)
    WV_Visible(true)
    WV_Resize()
    try ComCall(23, WV.ctrl)
    try {
        child := DllCall("user32\GetWindow", "ptr", G.Hwnd, "uint", 5, "ptr")
        if child {
            WinGetPos(&cx, &cy, &cw, &ch, "ahk_id " child)
            LogLine("показ: дочернее окно WebView " child " поз=" cx "," cy " размер=" cw "x" ch ", рамка=" FrameL "," FrameT)
        } else
            LogLine("показ: дочернее окно WebView не найдено")
    }
    PostJS("show")
    static captured := false
    if !captured {
        captured := true
        SetTimer(CaptureWV, -2500)           ; один раз сохраняем «снимок» WebView в PNG для диагностики
    }
    WinActivate("ahk_id " G.Hwnd)
    WV_Focus()
    Fading := false
}

HideOverlay() {
    global OverlayOn, Fading, WinRect, OnboardingRequired, TutorialSessionActive
    if OnboardingRequired || TutorialSessionActive
        return
    if !OverlayOn || Fading
        return
    Fading := true
    OverlayOn := false
    G.GetPos(&x, &y)
    G.GetClientPos(, , &w, &h)
    WinRect := {x: x, y: y, w: w, h: h}
    PostJS("hide")
    Sleep(200)                       ; плавное исчезновение делает CSS внутри страницы
    G.Hide()
    WV_Visible(false)
    Fading := false
    if PrevWin && WinExist("ahk_id " PrevWin)
        WinActivate("ahk_id " PrevWin)
}

; Перетаскивание и изменение размера (кнопка мыши уже зажата в WebView)
StartDrag() {
    global DragS
    MouseGetPos(&mx, &my)
    G.GetPos(&x, &y)
    DragS := {mx: mx, my: my, x: x, y: y}
    SetTimer(DragTick, 8)
}

DragTick() {
    if !GetKeyState("LButton", "P") {
        SetTimer(DragTick, 0)
        return
    }
    MouseGetPos(&mx, &my)
    G.Move(DragS.x + mx - DragS.mx, DragS.y + my - DragS.my)
}

StartResize(dir) {
    global RS
    MouseGetPos(&mx, &my)
    G.GetPos(&x, &y, &w, &h)
    RS := {d: dir, mx: mx, my: my, x: x, y: y, w: w, h: h}
    SetTimer(ResizeTick, 8)
}

ResizeTick() {
    if !GetKeyState("LButton", "P") {
        SetTimer(ResizeTick, 0)
        return
    }
    MouseGetPos(&mx, &my)
    dx := mx - RS.mx, dy := my - RS.my
    x := RS.x, y := RS.y, w := RS.w, h := RS.h
    d := RS.d
    if InStr(d, "r")
        w := Max(MIN_W, RS.w + dx)
    if InStr(d, "b")
        h := Max(MIN_H, RS.h + dy)
    if InStr(d, "l") {
        w := Max(MIN_W, RS.w - dx)
        x := RS.x + RS.w - w
    }
    if InStr(d, "t") {
        h := Max(MIN_H, RS.h - dy)
        y := RS.y + RS.h - h
    }
    G.Move(x, y, w, h)
}

; ---------------------------------------------------------------------------
;  WebView2 без внешних библиотек.
;  Ищем встроенный в runtime EmbeddedBrowserWebView.dll (есть в Windows 11 и в
;  Evergreen Runtime). Если рядом со скриптом лежит WebView2Loader.dll —
;  используется официальный загрузчик.
; ---------------------------------------------------------------------------
StartWebView() {
    global PageHtml
    PageHtml := LoadHtml()
    if PageHtml = "" {
        MsgBox("Не найден HTML-блок интерфейса в конце скрипта.`nЗапускайте файл как .ahk, а не как скомпилированный .exe.", APP_NAME, "Iconx")
        ExitApp()
    }
    DllCall("ole32\CoInitializeEx", "ptr", 0, "uint", 2)
    LogLine("Windows " A_OSVersion ", AHK " A_AhkVersion ", admin=" A_IsAdmin ", x" (A_PtrSize * 8))
    SetTimer(WV_Watchdog, -40000)
    TryCreateEnv()
}

; Несколько попыток с разными параметрами создания окружения: на разных
; версиях runtime внутренняя функция ведёт себя чуть по-разному.
TryCreateEnv() {
    global Attempt, Keep, HostG, HostHwnd, StrictQI, HostMode
    static modes := [["strict", "main"], ["loose", "main"], ["strict", "main"], ["loose", "main"]]
    Attempt += 1
    StrictQI := (modes[Attempt][1] = "strict")
    HostMode := modes[Attempt][2]
    dataDir := A_AppData "\AmazingBinder\WebView2\m" RenderMode "_a" Attempt
    try DirCreate(dataDir)
    HostHwnd := 0
    if HostG {
        try HostG.Destroy()
        HostG := 0
    }
    G.Show("NA x" WinRect.x " y" WinRect.y " w" WinRect.w " h" WinRect.h)   ; на время загрузки окно видно
    EnvSet("WEBVIEW2_ADDITIONAL_BROWSER_ARGUMENTS", RenderArgs)
    hh := HostHwnd ? HostHwnd : G.Hwnd
    try LogLine("попытка " Attempt ": QI=" modes[Attempt][1] ", host=" HostMode ", hwnd=" hh ", IsWindow=" DllCall("IsWindow", "ptr", hh)
        . ", style=" Format("0x{:X}", WinGetStyle(hh)) ", exstyle=" Format("0x{:X}", WinGetExStyle(hh))
        . ", dpi-thread=" DllCall("user32\GetAwarenessFromDpiAwarenessContext", "ptr", DllCall("user32\GetThreadDpiAwarenessContext", "ptr"), "int")
        . ", dpi-window=" DllCall("user32\GetAwarenessFromDpiAwarenessContext", "ptr", DllCall("user32\GetWindowDpiAwarenessContext", "ptr", hh, "ptr"), "int"))
    envH := MakeHandler(WV_OnEnv, 2, "{4E8A3389-C9D8-4BD2-B6B5-124FEE6CC14D}")
    Keep.Push(envH)
    hr := -1
    try {
        loader := FindLoader()
        if loader != "" {
            LogLine("  загрузчик: " loader)
            hr := DllCall(loader "\CreateCoreWebView2EnvironmentWithOptions", "ptr", 0, "wstr", dataDir, "ptr", 0, "ptr", envH.Ptr, "int")
        } else {
            emb := FindEmbeddedDll()
            LogLine("  встроенная dll: " emb)
            if emb != ""
                hr := DllCall(emb "\CreateWebViewEnvironmentWithOptionsInternal", "int", 1, "int", 0, "wstr", dataDir, "ptr", 0, "ptr", envH.Ptr, "int")
        }
    } catch as e {
        LogErr(e, "create-env")
    }
    if hr != 0
        WV_Fail("create-env", hr)
}

WV_Fail(stage, hr) {
    if WV.ctrl
        return
    code := Format("0x{:08X}", hr & 0xFFFFFFFF)
    LogLine("ОШИБКА попытка " Attempt ", этап " stage ", код " code)
    if Attempt = 1 && FindLoader() = "" {
        ; встроенный способ не сработал: берём официальный загрузчик Microsoft
        TrayTip("Скачиваю загрузчик WebView2 от Microsoft (один раз)...", APP_NAME)
        EnsureLoader()
    }
    if Attempt < 4 {
        SetTimer(TryCreateEnv, -300)
        return
    }
    MsgBox("Не удалось запустить WebView2 (" stage ", код " code ").`n`n"
        . "Пришлите файл журнала разработчику скрипта.`n`nЖурнал: " LOG_FILE, APP_NAME, "Iconx")
    ExitApp()
}

EnsureLoader() {
    tmp := A_Temp "\AmazingBinderWV2"
    try {
        DirCreate(tmp)
        pkg := tmp "\pkg.zip"
        Download("https://www.nuget.org/api/v2/package/Microsoft.Web.WebView2", pkg)
        RunWait('tar -xf "' pkg '" -C "' tmp '"', , "Hide")
        FileCopy(tmp "\runtimes\win-x64\native\WebView2Loader.dll", A_ScriptDir "\WebView2Loader.dll", 1)
        LogLine("WebView2Loader.dll скачан и сохранён рядом со скриптом")
    } catch as e {
        LogErr(e, "download-loader")
    }
}

ShowOffscreen() {
    try {
        WinSetTransparent(0, "ahk_id " G.Hwnd)
        G.Show("NA x-32000 y-32000 w" WinRect.w " h" WinRect.h)
    }
}

WV_Watchdog() {
    if WV.ctrl
        return
    LogLine("watchdog: WebView2 не ответил за 40 секунд")
    MsgBox("WebView2 не ответил за 40 секунд. Журнал: " LOG_FILE, APP_NAME, "Iconx")
    ExitApp()
}

LogLine(text) {
    try FileAppend(FormatTime(, "yyyy-MM-dd HH:mm:ss") " " text "`n", LOG_FILE, "UTF-8")
}

; Объект ICoreWebView2EnvironmentOptions (языковые настройки по умолчанию)
MakeOptions() {
    o := {}
    o.mem := Buffer(A_PtrSize * 12, 0)
    o.g1 := Buffer(16, 0)
    o.g2 := Buffer(16, 0)
    DllCall("ole32\CLSIDFromString", "wstr", "{2FDE08A8-1E9A-4766-8C05-95A9CEB9D1C5}", "ptr", o.g1)
    DllCall("ole32\CLSIDFromString", "wstr", "{00000000-0000-0000-C000-000000000046}", "ptr", o.g2)
    fns := [CallbackCreate(OptQI.Bind(o), "F", 3), CallbackCreate((p) => 2, "F", 1), CallbackCreate((p) => 1, "F", 1)
        , CallbackCreate(OptStr.Bind(""), "F", 2), CallbackCreate((p, v) => 0, "F", 2)
        , CallbackCreate(OptStr.Bind(""), "F", 2), CallbackCreate((p, v) => 0, "F", 2)
        , CallbackCreate(OptStr.Bind("86.0.616.0"), "F", 2), CallbackCreate((p, v) => 0, "F", 2)
        , CallbackCreate(OptBool, "F", 2), CallbackCreate((p, v) => 0, "F", 2)]
    NumPut("ptr", o.mem.Ptr + A_PtrSize, o.mem)
    for i, fp in fns
        NumPut("ptr", fp, o.mem, A_PtrSize * i)
    o.fns := fns
    o.Ptr := o.mem.Ptr
    return o
}

OptQI(o, p, riid, ppv) {
    if DllCall("ole32\IsEqualGUID", "ptr", riid, "ptr", o.g1.Ptr, "int") || DllCall("ole32\IsEqualGUID", "ptr", riid, "ptr", o.g2.Ptr, "int") {
        NumPut("ptr", o.mem.Ptr, ppv)
        return 0
    }
    NumPut("ptr", 0, ppv)
    return -2147467262                   ; E_NOINTERFACE
}

OptStr(str, p, pOut) {
    n := StrPut(str, "UTF-16")
    mem := DllCall("ole32\CoTaskMemAlloc", "uptr", n * 2, "ptr")
    StrPut(str, mem, n, "UTF-16")
    NumPut("ptr", mem, pOut)
    return 0
}

OptBool(p, pOut) {
    NumPut("int", 0, pOut)
    return 0
}

FindLoader() {
    for p in [A_ScriptDir "\WebView2Loader.dll", A_ScriptDir "\" (A_PtrSize = 8 ? "64bit" : "32bit") "\WebView2Loader.dll"]
        if FileExist(p)
            return p
    return ""
}

FindEmbeddedDll() {
    best := "", bestV := ""
    arch := A_PtrSize = 8 ? "x64" : "x86"
    for root in [EnvGet("ProgramFiles(x86)"), EnvGet("ProgramFiles"), EnvGet("LocalAppData")] {
        if root = ""
            continue
        Loop Files root "\Microsoft\EdgeWebView\Application\*", "D" {
            dll := A_LoopFilePath "\EBWebView\" arch "\EmbeddedBrowserWebView.dll"
            if FileExist(dll) && (bestV = "" || VerCompare(A_LoopFileName, bestV) > 0) {
                best := dll
                bestV := A_LoopFileName
            }
        }
    }
    return best
}

LoadHtml() {
    src := FileRead(A_ScriptFullPath, "UTF-8")
    a := "@@BEGIN_" "HTML@@"
    b := "@@END_" "HTML@@"
    p1 := InStr(src, a)
    if !p1
        return ""
    p1 += StrLen(a)
    p2 := InStr(src, b, false, p1)
    if !p2
        return ""
    return StrReplace(Trim(SubStr(src, p1, p2 - p1), "`r`n"), "@@APP_VERSION@@", APP_VERSION)
}

; --- минимальная реализация COM-обработчиков (IUnknown + Invoke) -------------
MakeHandler(cb, nargs, iid := "") {
    h := {cb: cb, iid: iid}
    h.mem := Buffer(A_PtrSize * 5, 0)
    h.g := []
    if iid != "" {
        for gs in ["{00000000-0000-0000-C000-000000000046}", iid] {
            g := Buffer(16, 0)
            DllCall("ole32\CLSIDFromString", "wstr", gs, "ptr", g)
            h.g.Push(g)
        }
    }
    h.qi := CallbackCreate(HandlerQI.Bind(h), "F", 3)
    h.ar := CallbackCreate((p) => 2, "F", 1)
    h.rl := CallbackCreate((p) => 1, "F", 1)
    h.iv := CallbackCreate(HandlerInvoke.Bind(h), "F", nargs + 1)
    NumPut("ptr", h.mem.Ptr + A_PtrSize, "ptr", h.qi, "ptr", h.ar, "ptr", h.rl, "ptr", h.iv, h.mem)
    h.Ptr := h.mem.Ptr
    return h
}

HandlerQI(h, p, riid, ppv) {
    LogIid(riid)
    if StrictQI && h.iid != "" {
        match := false
        for g in h.g
            if DllCall("ole32\IsEqualGUID", "ptr", riid, "ptr", g.Ptr, "int")
                match := true
        if !match {
            NumPut("ptr", 0, ppv)
            return -2147467262               ; E_NOINTERFACE
        }
    }
    NumPut("ptr", h.mem.Ptr, ppv)
    return 0
}

LogIid(riid) {
    buf := Buffer(80, 0)
    DllCall("ole32\StringFromGUID2", "ptr", riid, "ptr", buf, "int", 39)
    gs := StrGet(buf, "UTF-16")
    if !SeenIid.Has(gs) {
        SeenIid[gs] := 1
        LogLine("QueryInterface: " gs)
    }
}

HandlerInvoke(h, p, a1 := 0, a2 := 0) {
    try
        h.cb.Call(a1, a2)
    catch as e
        LogErr(e, "com-callback")
    return 0
}

WV_OnEnv(hr, env) {
    global WV, Keep
    if ((hr & 0xFFFFFFFF) != 0) || !env {
        WV_Fail("env-callback", hr)
        return
    }
    ObjAddRef(env)
    WV.env := env
    h := MakeHandler(WV_OnCtrl, 2, "{6C4819F3-C9B7-4260-8127-C9F5BDE7F68C}")
    Keep.Push(h)
    try
        ComCall(3, env, "ptr", (HostHwnd ? HostHwnd : G.Hwnd), "ptr", h.Ptr)   ; CreateCoreWebView2Controller
    catch as e {
        LogErr(e, "create-controller")
        WV_Fail("create-controller-call", HasProp(e, "Number") ? e.Number : 0)
    }
}

WV_OnCtrl(hr, ctrl) {
    global WV, Keep, HostG
    if WV.ctrl
        return
    if ((hr & 0xFFFFFFFF) != 0) || !ctrl {
        WV_Fail("controller", hr)
        return
    }
    LogLine("контроллер создан (попытка " Attempt ", host=" HostMode ")")
    ObjAddRef(ctrl)
    WV.ctrl := ctrl
    ComCall(25, ctrl, "ptr*", &core := 0)               ; get_CoreWebView2
    ObjAddRef(core)
    WV.core := core
    try {
        ComCall(3, core, "ptr*", &st := 0)              ; get_Settings
        ComCall(12, st, "int", 0)                       ; DevTools off (F12 занят под стоп)
        ComCall(14, st, "int", 0)                       ; контекстное меню off
        ComCall(18, st, "int", 0)                       ; зум off
        ObjRelease(st)
    }
    h := MakeHandler(WV_OnMsg, 2, "{57213F19-00E6-49FA-8E07-898EA01ECBD2}")
    Keep.Push(h)
    ComCall(34, core, "ptr", h.Ptr, "int64*", &tok := 0) ; add_WebMessageReceived
    WV_Resize()
    ComCall(6, core, "wstr", PageHtml)                  ; NavigateToString
    ConvertToOverlay()
    WV_Resize()
    try ComCall(23, ctrl)                                ; NotifyParentWindowPositionChanged
    if !OverlayOn
        try G.Hide()
}

WV_OnMsg(sender, args) {
    try {
        ComCall(5, args, "ptr*", &pStr := 0)            ; TryGetWebMessageAsString
        msg := StrGet(pStr, "UTF-16")
        DllCall("ole32\CoTaskMemFree", "ptr", pStr)
    } catch
        return
    SetTimer(HandleMsg.Bind(msg), -1)                   ; обрабатываем вне COM-колбэка
}

WV_Resize() {
    if !WV.ctrl
        return
    G.GetClientPos(, , &w, &h)
    if HostG && HostMode = "child"
        try HostG.Move(0, 0, w, h)
    rc := Buffer(16, 0)
    NumPut("int", 0, "int", 0, "int", w, "int", h, rc)
    try {
        if A_PtrSize = 8
            ComCall(6, WV.ctrl, "ptr", rc)              ; put_Bounds
        else
            ComCall(6, WV.ctrl, "int", 0, "int", 0, "int", w, "int", h)
    }
}

; Диагностика: снимок содержимого WebView прямо из браузера (не с экрана)
CaptureWV() {
    if !WV.core
        return
    path := A_ScriptDir "\webview-capture.png"
    stream := 0
    try {
        hr := DllCall("shlwapi\SHCreateStreamOnFileW", "wstr", path, "uint", 0x1001, "ptr*", &stream, "int")
        if hr != 0 || !stream {
            LogLine("capture: не удалось создать файл, hr=" hr)
            return
        }
        h := MakeHandler(CaptureDone.Bind(stream), 1)
        Keep.Push(h)
        ComCall(30, WV.core, "int", 0, "ptr", stream, "ptr", h.Ptr)      ; CapturePreview(PNG)
    } catch as e {
        LogErr(e, "capture")
    }
}

CaptureDone(stream, hr, *) {
    try ObjRelease(stream)
    LogLine("capture: готово, hr=0x" Format("{:X}", hr & 0xFFFFFFFF) ", файл webview-capture.png")
}

WV_Visible(v) {
    if WV.ctrl
        try ComCall(4, WV.ctrl, "int", v ? 1 : 0)       ; put_IsVisible
}

WV_Focus() {
    if WV.ctrl
        try ComCall(12, WV.ctrl, "int", 0)              ; MoveFocus(PROGRAMMATIC)
}

PostJS(kind, data := "") {
    if !WV.core
        return
    try ComCall(33, WV.core, "wstr", kind "`t" data)    ; PostWebMessageAsString
}

; ---------------------------------------------------------------------------
;  Сообщения из интерфейса
; ---------------------------------------------------------------------------
HandleMsg(msg) {
    global OnboardingRequired, TutorialSessionActive
    p := InStr(msg, "`t")
    kind := p ? SubStr(msg, 1, p - 1) : msg
    data := p ? SubStr(msg, p + 1) : ""
    try {
        switch kind {
            case "ready":
                SendInit()
            case "save":
                SaveSettings(data)
            case "sync":
                ApplySync(data)
            case "drag":
                StartDrag()
            case "resize":
                StartResize(data)
            case "hide":
                HideOverlay()
            case "close":
                ExitApp()
            case "diag":
                LogLine("diag " data)
            case "jserr":
                LogLine("JS: " data)
            case "tutorial-diagnostic":
                SaveTutorialDiagnostic(data)
            case "tutorial-diagnostics-open":
                DirCreate(TUTORIAL_DIAG_DIR)
                Run(TUTORIAL_DIAG_DIR)
            case "tutorial-session-start":
                TutorialSessionActive := true
            case "tutorial-session-end":
                TutorialSessionActive := false
            case "click":
                if SubStr(data, 1, 4) = "test"
                    PlayClick(true, SubStr(data, 6))      ; «test|путь»: проверка звука из ещё не сохранённых настроек
                else
                    PlayClick()
            case "backup":
                BackupSettings()
            case "opendata":
                Run(DATA_DIR)
            case "resetrender":
                ResetRender()
            case "pickwav":
                SetTimer(PickWav, -1)
            case "detect":
                SetTimer(DetectGame, -6000)
            case "profiles-save":
                WriteProfilesFile(data)
            case "profile-switch":
                SwitchProfile(data)
            case "profile-create":
                CreateProfileFiles(data)
            case "profile-delete":
                DeleteProfileFile(data)
            case "notes-save":
                SaveNotes(data)
            case "notes-reload":
                PostJS("notes", ReadNotes())
            case "notes-export":
                SaveNotesExport(data)
            case "notes-import":
                SetTimer(PickNotesImport, -1)
            case "open-url":
                if RegExMatch(data, "i)^https?://")
                    Run(data)
            case "wavload":
                SetTimer(SendWav.Bind(data), -1)
            case "tutorial-sticker":
                SendTutorialSticker(data)
            case "onboarding-show":
                OnboardingRequired := true
                SetTimer(ShowOverlay, -1)
            case "onboarding-complete":
                OnboardingRequired := false
                MarkOnboardingCompleted()
            case "ov-drag-start":
                SetTimer(OvEditStart, -1)
            case "run":
                f := StrSplit(data, "&")
                if f.Length >= 2 {
                    nm := UriDecode(f[1])
                    tx := UriDecode(f[2])
                    HideOverlay()
                    SetTimer(RunScript.Bind(nm, tx, true), -450)
                }
        }
    } catch as e {
        LogErr(e, "msg:" kind)
    }
}


SaveTutorialDiagnostic(data) {
    global TUTORIAL_DIAG_DIR, TUTORIAL_DIAG_FILE
    try {
        DirCreate(TUTORIAL_DIAG_DIR)
        if TUTORIAL_DIAG_FILE = "" {
            stamp := FormatTime(, "yyyyMMdd-HHmmss")
            TUTORIAL_DIAG_FILE := TUTORIAL_DIAG_DIR "\tutorial-" stamp ".log"
        }
        FileAppend("[" FormatTime(, "yyyy-MM-dd HH:mm:ss") "] " data "`r`n", TUTORIAL_DIAG_FILE, "UTF-8")
    } catch as e {
        LogErr(e, "tutorial-diagnostic")
    }
}

SendInit() {
    global OnboardingRequired
    txt := ""
    file := CurSettingsFile()
    if FileExist(file)
        try txt := FileRead(file, "UTF-8")

    ; В 1.8.1 seen находился внутри профиля. При миграции достаточно найти хотя бы один профиль,
    ; где старое обучение уже было отмечено как пройденное, и перенести это состояние на установку.
    profilesTxt := ReadProfilesFile()
    if RegExMatch(profilesTxt, '"onboardingCompleted"\s*:\s*true') {
        OnboardingRequired := false
    } else if HasLegacyOnboardingCompletion() {
        OnboardingRequired := false
        MarkOnboardingCompleted()
        profilesTxt := ReadProfilesFile()
    } else {
        OnboardingRequired := true
    }

    ; Передаём статус до init: JavaScript не должен принимать решение по локальному флагу профиля.
    PostJS("profiles", profilesTxt)
    PostJS("onboarding-status", OnboardingRequired ? "0" : "1")
    PostProfileCounts()
    PostJS("notes", ReadNotes())
    PostJS("init", txt)
    if RenderState = "test"
        SetTimer(AutoRenderTest, -1500)
    else if txt = ""
        SetTimer(ShowOverlay, -600)          ; первый запуск — сразу показываем обучение
}

SaveSettings(json) {
    WriteTextAtomic(CurSettingsFile(), json)
}

DetectGame() {
    try {
        exe := WinGetProcessName("A")
        if exe = "" || WinGetPID("A") = ProcessExist()
            PostJS("toast", "Не удалось определить игру: активно окно скрипта. Скройте оверлей (@toggle@) и кликните в окно игры.")
        else
            PostJS("gameexe", exe)
    }
}

; ---------------------------------------------------------------------------
;  Привязка клавиш
; ---------------------------------------------------------------------------
ApplySync(data) {
    global Registered, BindData, TypingKeys, Vars, BindList
    lines := StrSplit(data, "`n", "`r")
    c := StrSplit(lines[1], "&")
    if c.Length >= 6 {
        Cfg.chatKey := UriDecode(c[2]) || "F6"
        Cfg.strict := (c[3] = "1")
        Cfg.defDelay := Integer(c[4])
        Cfg.openWait := Integer(c[5])
        Cfg.gameExe := Trim(UriDecode(c[6]))
    }
    if c.Length >= 11 {
        Cfg.keyToggle := UriDecode(c[7]) || "Insert"
        Cfg.keyResume := UriDecode(c[8]) || "F2"
        Cfg.keyStop := UriDecode(c[9]) || "F12"
        Cfg.sound := (c[10] = "1")
        Cfg.soundFile := UriDecode(c[11])
        if c.Length >= 14 {
            Cfg.keySecPrev := UriDecode(c[13]) || "PgUp"
            Cfg.keySecNext := UriDecode(c[14]) || "PgDn"
        }
        ApplySpecialKeys()
    }
    if c.Length >= 12
        Cfg.confirmVars := (c[12] = "1")
    HotIf(HotCond)
    for hk in Registered
        try Hotkey("$" hk, "Off")
    Registered := Map()
    BindData := Map()
    newVars := Map()
    newVars.CaseSense := false
    newList := []
    Loop lines.Length - 1 {
        ln := lines[A_Index + 1]
        if SubStr(ln, 1, 5) = "@var&" {
            vp := StrSplit(ln, "&")
            if vp.Length >= 3
                newVars[UriDecode(vp[2])] := UriDecode(vp[3])
            continue
        }
        if SubStr(ln, 1, 4) = "@ov&" {
            for kv in StrSplit(SubStr(ln, 5), "&") {
                pr := StrSplit(kv, "=", , 2)
                if pr.Length >= 2
                    ApplyOvKey(pr[1], UriDecode(pr[2]))
            }
            continue
        }
        f := StrSplit(ln, "&")
        if f.Length < 4
            continue
        id := UriDecode(f[1])
        key := UriDecode(f[2])
        BindData[id] := {name: UriDecode(f[3]), text: UriDecode(f[4])}
        newList.Push({key: key, name: UriDecode(f[3]), tag: (f.Length >= 5 ? UriDecode(f[5]) : ""), label: (f.Length >= 6 ? UriDecode(f[6]) : key), tagName: (f.Length >= 7 ? UriDecode(f[7]) : "")})
        for hk in ExpandKey(key) {
            try {
                Hotkey("$" hk, OnBind.Bind(id), "On")
                Registered[hk] := true
            } catch as e {
                LogErr(e, "hotkey " hk)
            }
        }
    }
    HotIf()
    Vars := newVars
    BindList := newList
    RefreshBindOverlay()
    ; отслеживаем, что игрок печатает в игровом чате
    HotIf(TypCond)
    for k in TypingKeys
        try Hotkey("~" k, "Off")
    TypingKeys := [Cfg.chatKey]
    if Cfg.gameExe != ""
        TypingKeys.Push("t")
    for k in TypingKeys
        try Hotkey("~" k, MarkTyping, "On")
    HotIf()
}

ExpandKey(key) {
    out := [key]
    if RegExMatch(key, "^([\^!+#]*)Numpad(\d|Dot)$", &m) {
        nav := Map("0", "NumpadIns", "1", "NumpadEnd", "2", "NumpadDown", "3", "NumpadPgDn", "4", "NumpadLeft"
            , "5", "NumpadClear", "6", "NumpadRight", "7", "NumpadHome", "8", "NumpadUp", "9", "NumpadPgUp", "Dot", "NumpadDel")
        out.Push(m[1] nav[m[2]])             ; то же самое при выключенном NumLock
    }
    return out
}

GameActive() {
    if Cfg.gameExe = ""
        return true
    for exe in StrSplit(Cfg.gameExe, ",", " ")
        if exe != "" && WinActive("ahk_exe " exe)
            return true
    return false
}

IsBindActive(*) {
    return !(OverlayOn || IdModalOn || Typing || Running) && GameActive()
}

IsTypingActive(*) {
    return !OverlayOn && !IdModalOn && GameActive()
}

MarkTyping(*) {
    global Typing
    Typing := true
    SetTimer(ClearTyping, -25000)            ; страховка: флаг сам сбросится
}

ClearTyping(*) {
    global Typing
    Typing := false
}

OnBind(id, hk, *) {
    if Running || !BindData.Has(id)
        return
    b := BindData[id]
    WaitRelease(hk)
    RunScript(b.name, b.text)
}

WaitRelease(hk) {
    if RegExMatch(hk, "[^\^!+#$~*]+$", &m)
        KeyWait(m[0], "T2")
    for k in ["Alt", "Ctrl", "Shift", "LWin", "RWin"]
        KeyWait(k, "T1")
}

; ---------------------------------------------------------------------------
;  Выполнение отыгровки
; ---------------------------------------------------------------------------
; ---------------------------------------------------------------------------
;  Переменные с текстом: {звание}, {должность}... (значение запоминается)
; ---------------------------------------------------------------------------
ScriptVars(text) {
    names := []
    seen := Map()
    seen.CaseSense := false
    pos := 1
    while RegExMatch(text, "\{([\p{L}\p{N}_]{1,24})\}", &m, pos) {
        n := m[1]
        pos := m.Pos + m.Len
        if n = "id" || seen.Has(n)
            continue
        seen[n] := 1
        names.Push(n)
    }
    return names
}

FillVars(line, id, vals) {
    line := StrReplace(line, "{id}", id)
    for n, v in vals
        line := StrReplace(line, "{" n "}", v)
    return line
}

RenderVarLine(line, vals) {
    for k, v in vals
        line := StrReplace(line, "{" k "}", v = "" ? "…" : v)
    return line
}

RefreshVarLines(ctx, *) {
    vals := Map()
    vals.CaseSense := false
    for k, v in ctx.initVals
        vals[k] := v
    for f in ctx.fields
        vals[f.key] := f.edit.Value
    for i, tc in ctx.ctls
        tc.Text := RenderVarLine(ctx.lines[i], vals)
}

UnlockVar(ed, btn, *) {
    ed.Enabled := true
    btn.Enabled := false
    ed.Focus()
}

FinishVars(ctx, *) {
    for f in ctx.fields {
        if Trim(f.edit.Value) = "" {
            ToolTip("Заполните поле: " (f.isId ? "ID игрока" : "{" f.key "}"))
            SetTimer(() => ToolTip(), -1800)
            if f.edit.Enabled
                f.edit.Focus()
            return
        }
    }
    ctx.st.ok := true
    ctx.st.done := true
}

; Окно значений. Поля идут компактно друг под другом, а строки чата, куда подставится
; текст, показаны ОДИН раз внизу (зелёным). Окно центрируется и всегда помещается на экране.
; Для сохранённых значений спрашивает, оставить или изменить. Возвращает Map или "" при отмене.
AskVars(scriptName, text, names, needId) {
    global IdModalOn, Vars
    missing := false
    for n in names
        if !Vars.Has(n) || Vars[n] = ""
            missing := true
    if !missing && !needId && !Cfg.confirmVars {
        res := Map()
        for n in names
            res[n] := Vars[n]
        return res
    }
    keys := []
    if needId
        keys.Push("id")
    for n in names
        if Cfg.confirmVars || !Vars.Has(n) || Vars[n] = ""
            keys.Push(n)
    IdModalOn := true
    prev := WinExist("A")
    ctx := {fields: [], lines: [], ctls: [], initVals: Map(), st: {done: false, ok: false}}
    ctx.initVals.CaseSense := false
    for n in names
        if Vars.Has(n)
            ctx.initVals[n] := Vars[n]
    compact := keys.Length > 4
    g := Gui("+AlwaysOnTop -Caption +ToolWindow")
    g.BackColor := "1C1E24"
    g.MarginX := 24
    g.MarginY := 16
    g.SetFont("s12 w700 cE8EAF0", "Segoe UI")
    g.Add("Text", "w600 Background1C1E24 0x80", "Значения для отыгровки «" scriptName "»")
    for key in keys {
        isId := (key = "id")
        saved := (!isId && Vars.Has(key)) ? Vars[key] : ""
        locked := !isId && saved != "" && Cfg.confirmVars
        g.SetFont("s11 w700 c3DF58A", "Segoe UI")
        g.Add("Text", "xm y+" (compact ? 8 : 12) " w200 Background1C1E24 0x80", isId ? "ID игрока" : "{" key "}")
        if !compact {
            if locked
                hint := "Значение уже задано. Нажмите «Изменить», если оно поменялось."
            else if isId
                hint := "Введите номер игрока."
            else
                hint := "Введите текст. Он запомнится для следующих запусков."
            g.SetFont("s9 w400 c8A93A6", "Segoe UI")
            g.Add("Text", "x+8 yp+4 w390 Background1C1E24 0x80", hint)
        }
        g.SetFont("s12 w400 cE8EAF0", "Segoe UI")
        eopt := "xm y+3 w450 Background101114 -E0x200" (isId ? " Number Limit5" : "") (locked ? " +Disabled" : "")
        ed := g.Add("Edit", eopt, saved)
        if locked {
            btn := g.Add("Button", "x+10 yp-2 w130", "Изменить")
            btn.OnEvent("Click", UnlockVar.Bind(ed, btn))
        }
        ed.OnEvent("Change", RefreshVarLines.Bind(ctx))
        ctx.fields.Push({key: key, isId: isId, edit: ed})
    }
    ; строки чата, в которые попадёт текст (каждая показана один раз)
    chk := []
    for n in names
        chk.Push(n)
    if needId
        chk.Push("id")
    extra := 0
    for ln in StrSplit(text, "`n", "`r") {
        hit := false
        for k in chk {
            if InStr(ln, "{" k "}") {
                hit := true
                break
            }
        }
        if !hit
            continue
        clean := Trim(RegExReplace(ln, "i)<\s*(?:time[^>]*|pause)\s*>", ""))
        if clean = ""
            continue
        if ctx.lines.Length >= 5 {
            extra += 1
            continue
        }
        ctx.lines.Push(clean)
    }
    g.SetFont("s9 w400 c8A93A6", "Segoe UI")
    g.Add("Text", "xm y+14 w600 Background1C1E24 0x80", ctx.lines.Length > 1 ? "Так строки уйдут в чат (зелёным выделены строки, куда подставляется текст):" : "Так строка уйдёт в чат:")
    g.SetFont("s10 w600 c3DF58A", "Segoe UI")
    for ln in ctx.lines
        ctx.ctls.Push(g.Add("Text", "xm w600 " (StrLen(ln) > 62 ? "r2" : "r1") " Background1C1E24 0x80", ln))
    if extra {
        g.SetFont("s9 w400 c8A93A6", "Segoe UI")
        g.Add("Text", "xm w600 Background1C1E24 0x80", "…и ещё строк: " extra)
    }
    g.SetFont("s11 w600 cE8EAF0", "Segoe UI")
    okB := g.Add("Button", "Default xm y+16 w210", "Запустить отыгровку")
    caB := g.Add("Button", "x+10 yp w130", "Отмена")
    okB.OnEvent("Click", FinishVars.Bind(ctx))
    caB.OnEvent("Click", (*) => (ctx.st.done := true))
    g.OnEvent("Escape", (*) => (ctx.st.done := true))
    RefreshVarLines(ctx)
    g.Show("AutoSize xCenter yCenter")
    g.GetPos(&gx, &gy, &gw, &gh)
    if gy < 8
        g.Move(, 8)
    DwmRound(g.Hwnd)
    WinActivate("ahk_id " g.Hwnd)
    for f in ctx.fields {
        if f.edit.Enabled {
            f.edit.Focus()
            break
        }
    }
    while !ctx.st.done
        Sleep(25)
    res := ""
    if ctx.st.ok {
        res := Map()
        for f in ctx.fields
            res[f.key] := Trim(f.edit.Value)
        for n in names
            if !res.Has(n)
                res[n] := Vars[n]
        for f in ctx.fields {
            if !f.isId && (!Vars.Has(f.key) || Vars[f.key] !== res[f.key]) {
                Vars[f.key] := res[f.key]
                PostJS("varset", f.key "`t" res[f.key])      ; JS сохранит значение в настройках
            }
        }
    }
    g.Destroy()
    IdModalOn := false
    if prev && WinExist("ahk_id " prev)
        WinActivate("ahk_id " prev)
    Sleep(120)
    return res
}

BackupSettings() {
    settingsFile := CurSettingsFile()
    notesFile := NOTES_FILE
    if !FileExist(settingsFile) && !FileExist(notesFile) {
        PostJS("toast", "Пока нечего копировать: файлы настроек и заметок ещё не созданы")
        return
    }
    try {
        backupDir := DATA_DIR "\backup"
        DirCreate(backupDir)
        stamp := FormatTime(, "yyyyMMdd-HHmmss")
        copied := 0
        if FileExist(settingsFile) {
            FileCopy(settingsFile, backupDir "\settings-" ActiveProfile "-" stamp ".json", 1)
            copied += 1
        }
        if FileExist(notesFile) {
            FileCopy(notesFile, backupDir "\notes-" stamp ".json", 1)
            copied += 1
        }
        PostJS("toast", "Резервная копия создана: настройки и заметки (" copied " файл(а))")
        LogLine("backup: создано файлов " copied ", профиль=" ActiveProfile ", заметки=" (FileExist(notesFile) ? "да" : "нет"))
    } catch as e {
        LogErr(e, "backup")
        PostJS("toast", "Не удалось создать полную резервную копию")
    }
}

; Открывает нативный диалог Windows для импорта заметок.
; Это надёжнее скрытого input[type=file] внутри WebView2, который на некоторых
; конфигурациях может не открывать системный диалог по программному click().
PickNotesImport() {
    global G
    try G.Opt("+OwnDialogs")
    path := FileSelect(3, A_MyDocuments, "Выберите файл для импорта в заметки", "Заметки (*.txt; *.html; *.htm; *.md; *.markdown)")
    if path = ""
        return
    if !RegExMatch(path, "i)\.(txt|html|htm|md|markdown)$") {
        PostJS("toast", "Поддерживаются только TXT, HTML и Markdown")
        return
    }
    try {
        size := FileGetSize(path)
        if size > 8388608 {
            PostJS("toast", "Файл слишком большой для импорта (максимум 8 МБ)")
            return
        }
        content := FileRead(path, "UTF-8")
        SplitPath(path, &fileName)
        PostJS("notes-import", fileName "`t" content)
        LogLine("notes-import: выбран файл " fileName " (" size " байт)")
    } catch as e {
        LogErr(e, "notes-import")
        PostJS("toast", "Не удалось прочитать файл для импорта")
    }
}

; Получает UTF-8-файл от WebView2 в Base64 и показывает стандартный диалог сохранения.
SaveNotesExport(data) {
    parts := StrSplit(data, "`t")
    if parts.Length < 3 {
        PostJS("toast", "Не удалось подготовить файл экспорта")
        return
    }
    ext := StrLower(parts[1])
    fileName := parts[2]
    b64 := parts[3]
    if !InStr("|txt|html|md|", "|" ext "|") || b64 = "" {
        PostJS("toast", "Формат экспорта не поддерживается")
        return
    }
    if StrLen(b64) > 25000000 {
        PostJS("toast", "Файл слишком большой для экспорта через интерфейс")
        return
    }
    filter := ext = "txt" ? "Текст (*.txt)" : ext = "html" ? "HTML (*.html)" : "Markdown (*.md)"
    tmp := ""
    f := 0
    try {
        try G.Opt("+OwnDialogs")
        path := FileSelect("S16", A_MyDocuments "\" fileName, "Сохранить заметки", filter)
        if path = ""
            return
        if !RegExMatch(path, "i)\." ext "$") {
            path := RegExReplace(path, "\.[^\\.]+$") "." ext
        }
        byteCount := 0
        if !DllCall("crypt32\CryptStringToBinaryW", "wstr", b64, "uint", 0, "uint", 0x1, "ptr", 0, "uint*", &byteCount, "ptr", 0, "ptr", 0, "int") || byteCount <= 0 {
            PostJS("toast", "Не удалось декодировать файл экспорта")
            return
        }
        bytes := Buffer(byteCount)
        if !DllCall("crypt32\CryptStringToBinaryW", "wstr", b64, "uint", 0, "uint", 0x1, "ptr", bytes, "uint*", &byteCount, "ptr", 0, "ptr", 0, "int") {
            PostJS("toast", "Не удалось подготовить данные файла")
            return
        }
        tmp := path ".tmp"
        f := FileOpen(tmp, "w")
        if !IsObject(f) {
            PostJS("toast", "Не удалось создать файл для записи")
            return
        }
        written := f.RawWrite(bytes, byteCount)
        f.Close()
        if written != byteCount
            throw Error("Записано не всё содержимое файла экспорта")
        FileMove(tmp, path, 1)
        PostJS("toast", "Экспорт сохранён: " path)
        LogLine("notes-export: " path)
    } catch as e {
        try {
            if IsObject(f)
                f.Close()
        }
        try {
            if tmp != "" && FileExist(tmp)
                FileDelete(tmp)
        }
        LogErr(e, "notes-export")
        PostJS("toast", "Ошибка при сохранении файла экспорта")
    }
}

; ---------------------------------------------------------------------------
;  Профили: у каждого свой файл settings-<id>.json, список лежит в profiles.json
; ---------------------------------------------------------------------------
CurSettingsFile() {
    return DATA_DIR "\settings-" ActiveProfile ".json"
}

ReadProfilesFile() {
    txt := ""
    try txt := FileRead(PROFILES_FILE, "UTF-8")
    return txt
}

WriteTextAtomic(file, text) {
    tmp := file ".tmp"
    try {
        f := FileOpen(tmp, "w", "UTF-8-RAW")
        f.Write(text)
        f.Close()
        FileMove(tmp, file, 1)
        return true
    } catch as e {
        LogErr(e, "write " file)
    }
    return false
}

WriteProfilesFile(json) {
    global ActiveProfile
    if WriteTextAtomic(PROFILES_FILE, json) && RegExMatch(json, '"active"\s*:\s*"([\w-]+)"', &m)
        ActiveProfile := m[1]
}

; Единая отметка прохождения первоначального обучения для всей установки, не для отдельного профиля.
HasLegacyOnboardingCompletion() {
    global DATA_DIR
    Loop Files DATA_DIR "\settings-*.json" {
        txt := ""
        try txt := FileRead(A_LoopFilePath, "UTF-8")
        if RegExMatch(txt, '"seen"\s*:\s*true')
            return true
    }
    return false
}

MarkOnboardingCompleted() {
    profiles := ReadProfilesFile()
    if profiles = ""
        return
    if RegExMatch(profiles, '"onboardingCompleted"\s*:')
        profiles := RegExReplace(profiles, '"onboardingCompleted"\s*:\s*(true|false)', '"onboardingCompleted":true')
    else
        profiles := RegExReplace(profiles, '^\s*\{', '{"onboardingCompleted":true,')
    WriteProfilesFile(profiles)
}

; Первый запуск версии 1.5.0: settings.json становится профилем «Основной»
MigrateProfiles() {
    global ActiveProfile
    try DirCreate(DATA_DIR)
    if !FileExist(PROFILES_FILE) {
        old := DATA_DIR "\settings.json"
        try {
            if FileExist(old) {
                FileCopy(old, DATA_DIR "\settings-default.json", 1)
                FileMove(old, DATA_DIR "\settings.json.bak", 1)
                LogLine("профили: settings.json перенесён в профиль «Основной», оригинал сохранён как settings.json.bak")
            }
        } catch as e {
            LogErr(e, "migrate-profiles")
        }
        WriteTextAtomic(PROFILES_FILE, '{"active":"default","onboardingCompleted":false,"list":[{"id":"default","name":"Основной","color":"#B8A4FF"}]}')
    }
    if RegExMatch(ReadProfilesFile(), '"active"\s*:\s*"([\w-]+)"', &m)
        ActiveProfile := m[1]
}

SwitchProfile(id) {
    global ActiveProfile
    if !RegExMatch(id, "^[\w-]+$")
        return
    ActiveProfile := id
    txt := ""
    file := CurSettingsFile()
    if FileExist(file)
        try txt := FileRead(file, "UTF-8")
    LogLine("профиль: переключено на " id)
    PostJS("profile-loaded", txt)
    PostProfileCounts()
}

CreateProfileFiles(data) {
    parts := StrSplit(data, "`t")
    id := parts[1]
    if !RegExMatch(id, "^[\w-]+$")
        return
    dest := DATA_DIR "\settings-" id ".json"
    if parts.Length >= 2 && parts[2] = "1" && FileExist(CurSettingsFile()) && !FileExist(dest)
        try FileCopy(CurSettingsFile(), dest)
}

DeleteProfileFile(id) {
    if !RegExMatch(id, "^[\w-]+$") || id = ActiveProfile
        return
    f := DATA_DIR "\settings-" id ".json"
    if FileExist(f) {
        try {
            DirCreate(DATA_DIR "\backup")
            FileMove(f, DATA_DIR "\backup\deleted-" id "-" FormatTime(, "yyyyMMdd-HHmmss") ".json", 1)
        }
    }
}

; Сколько отыгровок в каждом профиле (считаем поля "text" в файлах)
PostProfileCounts() {
    out := ""
    Loop Files DATA_DIR "\settings-*.json" {
        id := RegExReplace(A_LoopFileName, "^settings-(.*)\.json$", "$1")
        txt := ""
        try txt := FileRead(A_LoopFilePath, "UTF-8")
        StrReplace(txt, '"text":', "", , &n)
        out .= (out = "" ? "" : "`t") id ":" n
    }
    PostJS("profcounts", out)
}

; ---------------------------------------------------------------------------
;  Заметки и звук (WAV → страница)
; ---------------------------------------------------------------------------
ReadNotes() {
    txt := ""
    try txt := FileRead(NOTES_FILE, "UTF-8")
    return txt
}

SaveNotes(json) {
    ; JSON формируется и проверяется в WebView2; сохраняем атомарно.
    if json = "" {
        LogLine("notes-save: отклонена пустая строка")
        return
    }
    WriteTextAtomic(NOTES_FILE, json)
}

SendTutorialSticker(name) {
    ; Файлы лежат рядом со скриптом в AmazingBinder_TutorialAssets.
    ; Входное имя строго ограничено двумя цифрами, чтобы исключить произвольные пути.
    if !RegExMatch(name, "^\d{2}$")
        return
    path := A_ScriptDir "\AmazingBinder_TutorialAssets\HuTao_Sticker_" name ".png"
    if !FileExist(path)
        return
    b64 := FileToBase64(path)
    if b64 != ""
        PostJS("tutorial-sticker-data", name "`t" b64)
}

SendWav(path) {
    if path = "" || !FileExist(path)
        return
    b64 := FileToBase64(path)
    if b64 = "" {
        PostJS("toast", "Файл звука не читается или больше 3 МБ")
        return
    }
    PostJS("wavdata", path "`t" b64)
}

FileToBase64(path) {
    try {
        f := FileOpen(path, "r")
        size := f.Length
        if size <= 0 || size > 3000000 {
            f.Close()
            return ""
        }
        buf := Buffer(size)
        f.RawRead(buf, size)
        f.Close()
        len := 0
        DllCall("crypt32\CryptBinaryToStringW", "ptr", buf, "uint", size, "uint", 0x40000001, "ptr", 0, "uint*", &len)
        out := Buffer(len * 2 + 2, 0)
        DllCall("crypt32\CryptBinaryToStringW", "ptr", buf, "uint", size, "uint", 0x40000001, "ptr", out, "uint*", &len)
        return StrGet(out, "UTF-16")
    } catch as e {
        LogErr(e, "base64")
    }
    return ""
}

; ---------------------------------------------------------------------------
;  Оверлей биндов поверх игры: прозрачный (chroma-key), клики проходят сквозь него
; ---------------------------------------------------------------------------
ToInt(v, def) {
    return IsInteger(v) ? Integer(v) : def
}

ApplyOvKey(k, v) {
    global OvCfg
    switch k {
        case "enabled": OvCfg.enabled := (v = "1")
        case "always": OvCfg.always := (v = "1")
        case "showAll": OvCfg.showAll := (v = "1")
        case "onlyCur": OvCfg.onlyCur := (v = "1")
        case "heads": OvCfg.heads := (v = "1")
        case "secKeys": OvCfg.secKeys := (v = "1")
        case "fsKey": OvCfg.fsKey := ToInt(v, 12)
        case "fsName": OvCfg.fsName := ToInt(v, 13)
        case "gap": OvCfg.gap := ToInt(v, 6)
        case "opacity": OvCfg.opacity := ToInt(v, 90)
        case "x": OvCfg.x := ToInt(v, -1)
        case "y": OvCfg.y := ToInt(v, -1)
        case "dx": OvCfg.dx := ToInt(v, 0)
        case "dy": OvCfg.dy := ToInt(v, 0)
        case "font": OvCfg.font := v
        case "cur": OvCfg.cur := v
        case "anchor": OvCfg.anchor := v
        case "layout": OvCfg.layout := v
        case "size": OvCfg.size := v
        case "keyStyle": OvCfg.keyStyle := v
        case "backdrop": OvCfg.backdrop := v
        case "colKey": OvCfg.colKey := v
        case "colName": OvCfg.colName := v
        case "colBadge": OvCfg.colBadge := v
        case "colHead": OvCfg.colHead := v
        case "colPanel": OvCfg.colPanel := v
        case "sections":
            m := Map()
            for sid in StrSplit(v, ",")
                if sid != ""
                    m[sid] := 1
            OvCfg.sections := m
    }
}

OvCollect() {
    items := []
    for b in BindList {
        if OvCfg.onlyCur {
            if b.tag != OvCfg.cur
                continue
        } else if !OvCfg.showAll && !OvCfg.sections.Has(b.tag)
            continue
        items.Push(b)
    }
    return items
}

; Группы подряд идущих биндов одного раздела (для заголовков разделов)
OvGroups(items) {
    groups := []
    cur := ""
    for it in items {
        if !IsObject(cur) || cur.tag != it.tag {
            cur := {tag: it.tag, name: it.tagName, items: []}
            groups.Push(cur)
        }
        cur.items.Push(it)
    }
    return groups
}

OvSizeK() {
    switch OvCfg.size {
        case "S": return 0.85
        case "L": return 1.2
        case "XL": return 1.45
    }
    return 1.0
}

; Цвет вида RRGGBB. Чисто чёрный занят под прозрачность окна, поэтому заменяем его почти чёрным.
OvColor(hex, def) {
    c := StrReplace(hex, "#", "")
    if !RegExMatch(c, "i)^[0-9a-f]{6}$")
        c := def
    if c = "000000"
        c := "010101"
    return c
}

; Базовая точка окна для выбранной точки экрана (в пикселях)
OvAnchorBase(w, h, sc) {
    M := Round(24 * sc)
    MB := (OvCfg.anchor = "br" || OvCfg.anchor = "custom") ? Round(210 * sc) : M     ; справа снизу — выше мини-HUD
    xl := M
    xc := (A_ScreenWidth - w) // 2
    xr := A_ScreenWidth - w - M
    yt := M
    ym := (A_ScreenHeight - h) // 2
    yb := A_ScreenHeight - h - MB
    switch OvCfg.anchor {
        case "tl": return [xl, yt]
        case "tc": return [xc, yt]
        case "tr": return [xr, yt]
        case "ml": return [xl, ym]
        case "mr": return [xr, ym]
        case "bl": return [xl, yb]
        case "bc": return [xc, yb]
    }
    return [xr, yb]
}

RoundCtrl(c, r) {
    try c.GetPos(, , &w, &h)
    catch
        return false
    if w <= 0 || h <= 0
        return false

    ; CreateRoundRectRgn ждёт ширину и высоту углового эллипса,
    ; то есть диаметр, а не радиус.
    d := Max(2, Round(r * 2))
    rgn := DllCall("gdi32\CreateRoundRectRgn", "int", 0, "int", 0, "int", w + 1, "int", h + 1, "int", d, "int", d, "ptr")
    if !rgn
        return false
    if !DllCall("user32\SetWindowRgn", "ptr", c.Hwnd, "ptr", rgn, "int", true) {
        DllCall("gdi32\DeleteObject", "ptr", rgn)
        return false
    }
    return true
}

; Капсула — отдельное окно с собственным регионом скругления.
; Это принципиально: SetWindowRgn на дочернем Text-контроле не даёт надёжной
; маскировки на прозрачном layered-оверлее и может оставлять квадратную подложку.
DestroyOvCapsules() {
    global OvCapsules
    for cap in OvCapsules {
        try cap.gui.Destroy()
    }
    OvCapsules := []
}

ShowOvCapsules(editMode := false) {
    global OvCapsules, OvGeom, OvCfg
    alpha := editMode ? 255 : Round(OvCfg.opacity / 100 * 255)
    ; Подложки показываем первыми. Основное прозрачное окно с заголовками
    ; показывается после них и остаётся верхним слоем с текстом/заголовками.
    for cap in OvCapsules {
        cap.gui.Show("NA x" (OvGeom.x + cap.x) " y" (OvGeom.y + cap.y) " w" cap.w " h" cap.h)
        RoundOverlayWindow(cap.gui.Hwnd, cap.w, cap.h, cap.h // 2)
        WinSetTransColor("000000 " alpha, "ahk_id " cap.gui.Hwnd)
        DllCall("user32\RedrawWindow", "ptr", cap.gui.Hwnd, "ptr", 0, "ptr", 0, "uint", 0x185)
    }
}

HideOvCapsules() {
    global OvCapsules
    for cap in OvCapsules {
        try cap.gui.Hide()
    }
}

KeepOvCapsulesBehindMain() {
    global OvCapsules, OvGui
    if !IsObject(OvGui)
        return
    ; Вставляем каждую капсулу непосредственно под прозрачным главным окном.
    ; Так заголовки остаются поверх, а отдельные капсулы видны через его прозрачный фон.
    for cap in OvCapsules
        DllCall("user32\SetWindowPos", "ptr", cap.gui.Hwnd, "ptr", OvGui.Hwnd
            , "int", 0, "int", 0, "int", 0, "int", 0, "uint", 0x0013)
}

; Скругляет само окно оверлея биндов. Прозрачный layered-GUI не получает
; скругление автоматически, поэтому используем DWM на Windows 11 и регион окна как fallback.
RoundOverlayWindow(hwnd, w, h, radius) {
    if !hwnd || w <= 0 || h <= 0
        return false
    if VerCompare(A_OSVersion, "10.0.22000") >= 0
        DwmRound(hwnd)
    d := Max(2, Round(radius * 2))
    rgn := DllCall("gdi32\CreateRoundRectRgn", "int", 0, "int", 0, "int", w + 1, "int", h + 1, "int", d, "int", d, "ptr")
    if !rgn
        return false
    if !DllCall("user32\SetWindowRgn", "ptr", hwnd, "ptr", rgn, "int", true) {
        DllCall("gdi32\DeleteObject", "ptr", rgn)
        return false
    }
    return true
}

OvSigOf(items, editMode) {
    s := editMode "|" OvCfg.fsKey "|" OvCfg.fsName "|" OvCfg.font "|" OvCfg.gap "|" OvCfg.opacity "|" OvCfg.x "|" OvCfg.y
        . "|" OvCfg.anchor "|" OvCfg.dx "|" OvCfg.dy "|" OvCfg.layout "|" OvCfg.size "|" OvCfg.keyStyle "|" OvCfg.backdrop "|" OvCfg.heads
        . "|" OvCfg.colKey OvCfg.colName OvCfg.colBadge OvCfg.colHead OvCfg.colPanel "|" OvCfg.cur "|" OvCfg.onlyCur
    for it in items
        s .= "|" it.label "=" it.name "@" it.tag "@" it.tagName
    return s
}

; Одна строка оверлея: клавиша (плашка, [скобки] или просто текст) и название. Возвращает {w, h, capsule}.
OvDrawRow(g, it, rx, ry, ptK, ptN, sc, k, nameBg, fnt) {
    bd := OvCfg.backdrop
    kst := OvCfg.keyStyle
    colKey := OvColor(OvCfg.colKey, "F2F3F5")
    colName := OvColor(OvCfg.colName, "F2F3F5")
    colBadge := OvColor(OvCfg.colBadge, "2B2E35")
    colPanel := OvColor(OvCfg.colPanel, "16181D")
    padX := Round(9 * sc * k)
    padY := Round(3 * sc * k)
    inner := Round(10 * sc * k)
    label := (kst = "bracket") ? "[" it.label "]" : it.label

    ; В режиме «Капсулы» каждая запись строится в отдельном окне:
    ; 1) фон строки — собственное окно colPanel;
    ; 2) поверх фона — клавиша и название действия;
    ; 3) скругляется регион самого окна, поэтому углы обрезают только фон
    ;    конкретной записи и никогда не перекрывают текст.
    if bd = "pill" {
        cg := Gui("+AlwaysOnTop -Caption +ToolWindow +E0x08000000 +E0x20 -DPIScale")
        cg.BackColor := colPanel
        cg.MarginX := 0
        cg.MarginY := 0

        cg.SetFont("s" ptK " w700 c" colKey, fnt)
        ; В режиме «Капсулы» у клавиши нет собственной серой плашки.
        ; Она и название действия находятся на одной общей тёмной подложке.
        keyOpts := "x" padX " y" padY " +0x200 BackgroundTrans"
        kc := cg.Add("Text", keyOpts, label)
        kc.GetPos(, , &kw, &kh)
        rowH := kh + padY * 2
        if kst = "badge" {
            kw := Max(kw + padX * 2, Round(30 * sc * k))
            kc.Move(padX, 0, kw, rowH)
        } else {
            kw += Round(6 * sc * k)
            kc.Move(padX, 0, kw, rowH)
        }

        cg.SetFont("s" ptN " w600 c" colName, fnt)
        nm := cg.Add("Text", "x" (padX + kw + inner) " y0 h" rowH " +0x200 BackgroundTrans", it.name)
        nm.GetPos(, , &nw, &nh)
        rowH := Max(rowH, nh + padY * 2)
        ; Клавиша и подпись вертикально центрируются внутри единой капсулы.
        ; Клавиша остаётся текстом без отдельного фона и отдельного контура.
        ; Скругляется только окно-подложка всей пары «клавиша + действие».
        kc.Move(padX, 0, kw, rowH)
        nm.Move(padX + kw + inner, 0, nw, rowH)

        total := padX + kw + inner + nw + padX
        return {w: total, h: rowH, capsule: cg}
    }

    ; Обычные режимы («Без подложки» и «Плашка») остаются в основном GUI.
    keyBg := (bd = "panel") ? "BackgroundTrans" : nameBg
    g.SetFont("s" ptK " w700 c" colKey, fnt)
    if kst = "badge"
        kc := g.Add("Text", "x" rx " y" ry " +0x200 Center Background" colBadge, label)
    else
        kc := g.Add("Text", "x" rx " y" ry " +0x200 " keyBg, label)
    kc.GetPos(, , &kw, &kh)
    rowH := kh + padY * 2
    if kst = "badge" {
        kw := Max(kw + padX * 2, Round(30 * sc * k))
        kc.Move(rx, ry, kw, rowH)
        RoundCtrl(kc, Round(8 * sc * k))
    } else {
        kw += Round(6 * sc * k)
        kc.Move(rx, ry, kw, rowH)
    }
    g.SetFont("s" ptN " w600 c" colName, fnt)
    nm := g.Add("Text", "x" (rx + kw + inner) " y" ry " h" rowH " +0x200 " nameBg, it.name)
    nm.GetPos(, , &nw)
    total := kw + inner + nw
    return {w: total, h: rowH, capsule: 0}
}

RefreshBindOverlay(editMode := false) {
    global OvGui, OvGeom, OvVisible, OvSig, OvCapsules
    editMode := editMode || OvEditing
    items := OvCollect()
    if !items.Length && editMode
        items := [{key: "F1", label: "F1", name: "Пример бинда", tag: "a", tagName: "Общее"}
            , {key: "F2", label: "F2", name: "Ещё один бинд", tag: "a", tagName: "Общее"}
            , {key: "F3", label: "F3", name: "Бинд из другого раздела", tag: "b", tagName: "Общее 2"}]
    sig := OvSigOf(items, editMode)
    if IsObject(OvGui) && sig = OvSig
        return
    if IsObject(OvGui) {
        try OvGui.Destroy()
        OvGui := 0
    }
    DestroyOvCapsules()
    OvVisible := false
    OvSig := sig
    if !items.Length
        return
    sc := Max(0.75, A_ScreenHeight / 1080)
    k := OvSizeK()
    fz := A_ScreenDPI / 96
    ptK := Max(6, Round(OvCfg.fsKey * 0.75 * sc * k / fz))
    ptN := Max(6, Round(OvCfg.fsName * 0.75 * sc * k / fz))
    ptH := Max(6, Round(OvCfg.fsName * 0.81 * sc * k / fz))
    gap := Round(OvCfg.gap * sc * k * (OvCfg.layout = "compact" ? 0.5 : 1))
    hgap := Round(14 * sc * k)
    bd := OvCfg.backdrop
    colHead := OvColor(OvCfg.colHead, "B8A4FF")
    colPanel := OvColor(OvCfg.colPanel, "16181D")
    fnt := OvCfg.font
    g := Gui("+AlwaysOnTop -Caption +ToolWindow +E0x08000000 -DPIScale" (editMode ? "" : " +E0x20"))
    g.BackColor := "000000"                  ; чёрный — цвет прозрачности окна
    g.MarginX := 0
    g.MarginY := 0
    editPad := editMode ? Round(10 * sc) : 0
    panelPad := (bd = "panel") ? Round(12 * sc * k) : 0
    padOut := editPad + panelPad
    back := 0
    if editMode && bd != "pill"
        back := g.Add("Text", "x0 y0 w20 h20 Background15171B", "")
    panelCtl := 0
    if bd = "panel"
        panelCtl := g.Add("Text", "x" editPad " y" editPad " w20 h20 Background" colPanel, "")
    nameBg := (bd = "none" && editMode) ? "Background15171B" : "BackgroundTrans"
    groups := OvCfg.heads ? OvGroups(items) : [{tag: "", name: "", items: items}]
    y := padOut
    maxRight := padOut
    if OvCfg.layout != "row" {
        capsules := []
        for grp in groups {
            rx := padOut
            if OvCfg.heads {
                g.SetFont("s" ptH " w700 c" ((OvCfg.onlyCur || grp.tag = OvCfg.cur) ? colHead : "8A93A6"), fnt)
                hd := g.Add("Text", "x" padOut " y" y " " nameBg, grp.name)
                hd.GetPos(, , &hw, &hh)
                maxRight := Max(maxRight, padOut + hw)
                y += hh + Round(gap * 0.8)
                rx := padOut + hgap
            }
            for it in grp.items {
                r := OvDrawRow(g, it, rx, y, ptK, ptN, sc, k, nameBg, fnt)
                if r.capsule
                    capsules.Push({gui: r.capsule, x: rx, y: y, w: r.w, h: r.h})
                maxRight := Max(maxRight, rx + r.w)
                y += r.h + gap
            }
            if OvCfg.heads
                y += Round(gap * 1.4)
        }
        y -= gap + (OvCfg.heads ? Round(gap * 1.4) : 0)
        OvCapsules := capsules
        totalH := y + padOut
    } else {
        capsules := []
        rx := padOut
        rowH := 0
        hdrs := []
        itemGap := Round(14 * sc * k)
        for grp in groups {
            if OvCfg.heads {
                g.SetFont("s" ptH " w700 c" ((OvCfg.onlyCur || grp.tag = OvCfg.cur) ? colHead : "8A93A6"), fnt)
                hd := g.Add("Text", "x" rx " y" y " " nameBg, grp.name)
                hd.GetPos(, , &hw)
                hdrs.Push(hd)
                rx += hw + hgap
            }
            for it in grp.items {
                r := OvDrawRow(g, it, rx, y, ptK, ptN, sc, k, nameBg, fnt)
                if r.capsule
                    capsules.Push({gui: r.capsule, x: rx, y: y, w: r.w, h: r.h})
                rowH := Max(rowH, r.h)
                rx += r.w + itemGap
            }
            if OvCfg.heads
                rx += hgap
        }
        maxRight := rx - itemGap - (OvCfg.heads ? hgap : 0)
        for hd in hdrs {
            hd.GetPos(, , , &hh)
            hd.Move(, y + (rowH - hh) // 2)
        }
        totalH := y + rowH + padOut
        OvCapsules := capsules
    }
    totalW := maxRight + padOut
    if back {
        back.Move(0, 0, totalW, totalH)
        RoundCtrl(back, Round(14 * sc))
    }
    if panelCtl {
        panelCtl.Move(editPad, editPad, totalW - editPad * 2, totalH - editPad * 2)
        RoundCtrl(panelCtl, Round(14 * sc * k))
    }
    nw := totalW - editPad * 2
    nh := totalH - editPad * 2
    if OvCfg.anchor = "custom" && OvCfg.x >= 0 && OvCfg.y >= 0 {
        x0 := OvCfg.x
        y0 := OvCfg.y
    } else {
        bs := OvAnchorBase(nw, nh, sc)
        x0 := bs[1] + Round(OvCfg.dx * sc)
        y0 := bs[2] + Round(OvCfg.dy * sc)
    }
    x0 := Max(0, Min(x0, A_ScreenWidth - nw))
    y0 := Max(0, Min(y0, A_ScreenHeight - nh))
    OvGeom := {x: x0 - editPad, y: y0 - editPad, w: totalW, h: totalH, pad: editPad}
    OvGui := g
    if OvEditing
        OvShowEdit()
}

ShowBindOverlay() {
    global OvVisible
    if !IsObject(OvGui) || OvVisible
        return
    ShowOvCapsules(false)
    OvGui.Show("NA x" OvGeom.x " y" OvGeom.y " w" OvGeom.w " h" OvGeom.h)
    KeepOvCapsulesBehindMain()
    if OvCfg.backdrop = "panel"
        RoundOverlayWindow(OvGui.Hwnd, OvGeom.w, OvGeom.h, Round(14 * Max(0.75, A_ScreenHeight / 1080)))
    WinSetTransColor("000000 " Round(OvCfg.opacity / 100 * 255), "ahk_id " OvGui.Hwnd)
    ; принудительная перерисовка: без неё после смены позиции под буквами мог оставаться чёрный фон
    DllCall("user32\RedrawWindow", "ptr", OvGui.Hwnd, "ptr", 0, "ptr", 0, "uint", 0x185)
    OvVisible := true
}

HideBindOverlay() {
    global OvVisible
    if IsObject(OvGui)
        OvGui.Hide()
    HideOvCapsules()
    OvVisible := false
}

OvShowEdit() {
    global OvVisible
    if !IsObject(OvGui)
        return
    ShowOvCapsules(true)
    OvGui.Show("NA x" OvGeom.x " y" OvGeom.y " w" OvGeom.w " h" OvGeom.h)
    KeepOvCapsulesBehindMain()
    if OvCfg.backdrop = "panel"
        RoundOverlayWindow(OvGui.Hwnd, OvGeom.w, OvGeom.h, Round(14 * Max(0.75, A_ScreenHeight / 1080)))
    WinSetTransColor("000000 255", "ahk_id " OvGui.Hwnd)
    DllCall("user32\RedrawWindow", "ptr", OvGui.Hwnd, "ptr", 0, "ptr", 0, "uint", 0x185)
    OvVisible := true
}

OvTick() {
    if OvEditing
        return
    want := OvCfg.enabled && !OverlayOn && !IdModalOn && (OvCfg.always || GameActive()) && BindList.Length
    if want && !OvVisible
        ShowBindOverlay()
    else if !want && OvVisible
        HideBindOverlay()
}

; Клавиши переключения разделов работают, только пока оверлей виден в игре (иначе клавиша уходит в игру)
CondSec(*) {
    return OvCfg.enabled && OvCfg.secKeys && OvVisible && !OverlayOn && !IdModalOn && !Typing && !Running
}

OvPrevSec(*) {
    OvStepSection(-1)
}

OvNextSec(*) {
    OvStepSection(1)
}

OvStepSection(dir) {
    ids := []
    seen := Map()
    for b in BindList {
        if !seen.Has(b.tag) {
            seen[b.tag] := 1
            ids.Push(b.tag)
        }
    }
    if ids.Length < 2
        return
    idx := 0
    for i, sid in ids
        if sid = OvCfg.cur
            idx := i
    n := idx ? idx + dir : (dir > 0 ? 1 : ids.Length)
    if n < 1
        n := ids.Length
    if n > ids.Length
        n := 1
    OvCfg.cur := ids[n]
    RefreshBindOverlay()
    PostJS("curtag", OvCfg.cur)
}

OvLButtonDown(wParam, lParam, msg, hwnd) {
    if OvEditing && IsObject(OvGui) && hwnd = OvGui.Hwnd
        PostMessage(0xA1, 2, , , "ahk_id " hwnd)         ; перетаскивание за любую точку списка
}

; Режим «Настроить положение»: главное окно скрыто, список можно перетащить мышью
OvEditStart() {
    global OvEditing, OvOld, OvPanel
    if OvEditing
        return
    HideOverlay()
    OvEditing := true
    OvOld := {x: OvCfg.x, y: OvCfg.y, dx: OvCfg.dx, dy: OvCfg.dy}
    RefreshBindOverlay(true)
    pn := Gui("+AlwaysOnTop -Caption +ToolWindow +E0x08000000 -DPIScale")
    pn.BackColor := "1C1E24"
    pn.MarginX := 14
    pn.MarginY := 12
    pn.SetFont("s9 w400 c8A93A6", "Segoe UI")
    pn.Add("Text", "x14 y12 w422 Background1C1E24 0x80", "Перетащите список мышью в нужное место и нажмите «Сохранить».")
    pn.SetFont("s10 w700 cE8EAF0", "Segoe UI")
    bR := pn.Add("Text", "x14 y+10 w96 h34 +0x200 +0x100 Center Background3A3F4B", "Сброс")
    pn.SetFont("s12 w700 c06210F", "Segoe UI")
    bS := pn.Add("Text", "x+10 yp-8 w210 h50 +0x200 +0x100 Center Background3DD68C", "Сохранить")
    pn.SetFont("s10 w700 cFFFFFF", "Segoe UI")
    bC := pn.Add("Text", "x+10 yp+8 w96 h34 +0x200 +0x100 Center BackgroundC94A4A", "Отмена")
    bR.OnEvent("Click", OvReset)
    bS.OnEvent("Click", OvSave)
    bC.OnEvent("Click", OvCancel)
    for c in [bR, bS, bC]
        RoundCtrl(c, 8)
    pn.Show("NA AutoSize xCenter y28")
    DwmRound(pn.Hwnd)
    OvPanel := pn
}

OvReset(*) {
    if OvCfg.anchor = "custom" {
        OvCfg.x := -1
        OvCfg.y := -1
    } else {
        OvCfg.dx := 0
        OvCfg.dy := 0
    }
    RefreshBindOverlay(true)
}

; «Сохранить»: для точки экрана запоминаем сдвиг от неё, для свободного положения — координаты
OvSave(*) {
    if IsObject(OvGui) {
        OvGui.GetPos(&wx, &wy)
        sc := Max(0.75, A_ScreenHeight / 1080)
        nx := wx + OvGeom.pad
        ny := wy + OvGeom.pad
        if OvCfg.anchor = "custom" {
            OvCfg.x := nx
            OvCfg.y := ny
            PostJS("ovpos", "c`t" nx "`t" ny)
        } else {
            bs := OvAnchorBase(OvGeom.w - OvGeom.pad * 2, OvGeom.h - OvGeom.pad * 2, sc)
            OvCfg.dx := Round((nx - bs[1]) / sc)
            OvCfg.dy := Round((ny - bs[2]) / sc)
            PostJS("ovpos", "a`t" OvCfg.dx "`t" OvCfg.dy)
        }
    }
    OvEditEnd()
}

OvCancel(*) {
    OvCfg.x := OvOld.x
    OvCfg.y := OvOld.y
    OvCfg.dx := OvOld.dx
    OvCfg.dy := OvOld.dy
    OvEditEnd()
}

OvEditEnd() {
    global OvEditing, OvPanel
    OvEditing := false
    if IsObject(OvPanel) {
        try OvPanel.Destroy()
        OvPanel := 0
    }
    RefreshBindOverlay(false)
    ShowOverlay()
}

; Единицы в теге <time 5с>: мс, с (сек), мин. Без единицы число считается миллисекундами.
UnitMs(u) {
    switch StrLower(u) {
        case "с", "сек", "s", "sec":
            return 1000
        case "мин", "min", "м", "m":
            return 60000
    }
    return 1
}

ParseSteps(text) {
    raw := []
    for ln in StrSplit(text, "`n", "`r") {
        pos := 1
        while RegExMatch(ln, "i)<\s*(?:time\s*(\d+(?:[.,]\d+)?)\s*(мс|ms|мин|min|сек|sec|с|s|м|m)?|pause)\s*>", &m, pos) {
            AddText(raw, SubStr(ln, pos, m.Pos - pos))
            if m[1] != ""
                raw.Push({t: "wait", ms: Round(Number(StrReplace(m[1], ",", ".")) * UnitMs(m[2]))})
            else
                raw.Push({t: "pause"})
            pos := m.Pos + m.Len
        }
        AddText(raw, SubStr(ln, pos))
    }
    minMs := Cfg.strict ? 3000 : 0
    out := []
    for i, st in raw {
        if st.t = "wait"
            st.ms := Max(st.ms, minMs)
        out.Push(st)
        if st.t = "send" && i < raw.Length && raw[i + 1].t = "send"
            out.Push({t: "wait", ms: Max(Cfg.defDelay, minMs)})
    }
    return out
}

AddText(arr, s) {
    s := Trim(s)
    if s != ""
        arr.Push({t: "send", s: s})
}

RunScript(name, text, fromUi := false) {
    global Running, Paused, CancelFlag, ResumeFlag
    if Running
        return
    if fromUi && !GameActive() {
        TrayTip("Окно игры не активно. Проверьте «Процесс игры» в настройках.", APP_NAME)
        return
    }
    steps := ParseSteps(text)
    if !steps.Length
        return
    id := ""
    vals := Map()
    names := ScriptVars(text)
    needId := InStr(text, "{id}")
    if names.Length {
        res := AskVars(name, text, names, needId)
        if !IsObject(res)
            return
        if needId
            id := res["id"]
        for n in names
            vals[n] := res[n]
    } else if needId {
        id := AskId()
        if id = ""
            return
    }
    total := 0
    rest := []
    rest.Length := steps.Length
    acc := 0
    Loop steps.Length {
        i := steps.Length - A_Index + 1
        rest[i] := acc
        if steps[i].t = "wait"
            acc += steps[i].ms
    }
    total := acc
    Running := true
    CancelFlag := false
    Paused := false
    ResumeFlag := false
    HudShow("▶ RP: " name)
    saved := ""
    try {
        for i, st in steps {
            if CancelFlag
                break
            switch st.t {
                case "send":
                    line := FillVars(st.s, id, vals)
                    if Cfg.strict && RegExMatch(line, "i)^\s*/(cuff|deject)\b")
                        continue                     ; автоматизация этих команд запрещена
                    SendChatLine(line)
                case "wait":
                    WaitMs(st.ms, rest[i], total)
                case "pause":
                    DoPause()
            }
        }
    } catch as e {
        LogErr(e, "run")
    } finally {
        Running := false
        Paused := false
    }
    if CancelFlag
        HudEnd("⛔ Отыгровка остановлена", "FFD84D")
    else
        HudEnd("✔ Отыгровка завершена", "39FF14")
}

WaitMs(ms, restAfter, total) {
    endT := A_TickCount + ms
    Loop {
        left := endT - A_TickCount
        if left <= 0 || CancelFlag
            break
        HudUpdate(left + restAfter, total, "run")
        Sleep(Min(left, 60))
    }
}

DoPause() {
    global Paused, ResumeFlag
    Paused := true
    ResumeFlag := false
    HudUpdate(0, 0, "pause")
    while !ResumeFlag && !CancelFlag
        Sleep(30)
    Paused := false
}

StopRun(*) {
    global CancelFlag
    CancelFlag := true
}

ResumeRun(*) {
    global ResumeFlag
    ResumeFlag := true
}

; Отправка строки в чат через буфер обмена (кириллица не зависит от раскладки)
SendChatLine(line) {
    try
        saved := ClipboardAll()
    catch
        saved := ""
    A_Clipboard := ""
    A_Clipboard := line
    if !ClipWait(1) {
        if saved != ""
            A_Clipboard := saved
        return
    }
    SendEvent("{" Cfg.chatKey "}")
    Sleep(Cfg.openWait)
    SendEvent("^{vk56sc02F}")                ; Ctrl+V независимо от раскладки
    Sleep(90)
    SendEvent("{Enter}")
    Sleep(140)
    if saved != ""
        A_Clipboard := saved
}

; ---------------------------------------------------------------------------
;  Окно «Введите ID игрока»
; ---------------------------------------------------------------------------
AskId() {
    global IdModalOn
    IdModalOn := true
    prev := WinExist("A")
    st := {done: false, val: ""}
    ig := Gui("+AlwaysOnTop -Caption +ToolWindow")
    ig.BackColor := "1C1E24"
    ig.MarginX := 22
    ig.MarginY := 18
    ig.SetFont("s12 w600 cE8EAF0", "Segoe UI")
    ig.Add("Text", "w250 Background1C1E24", "Введите ID игрока")
    ig.SetFont("s16 w600 cB8A4FF", "Segoe UI")
    ed := ig.Add("Edit", "w250 Number Limit5 Center -E0x200 Background101114")
    ig.SetFont("s9 w400 c8A93A6", "Segoe UI")
    ig.Add("Text", "w250 Center Background1C1E24", "Enter — начать, Esc — отмена")
    ok := ig.Add("Button", "Default x-100 y-100 w1 h1")
    ok.OnEvent("Click", (*) => (st.val := Trim(ed.Value), st.done := (st.val != "")))
    ig.OnEvent("Escape", (*) => (st.done := true))
    ig.Show("AutoSize xCenter y" Round(A_ScreenHeight * 0.38))
    DwmRound(ig.Hwnd)
    WinActivate("ahk_id " ig.Hwnd)
    ed.Focus()
    while !st.done
        Sleep(25)
    ig.Destroy()
    IdModalOn := false
    if prev && WinExist("ahk_id " prev)
        WinActivate("ahk_id " prev)
    Sleep(120)
    return st.val
}

; ---------------------------------------------------------------------------
;  Мини-HUD справа снизу (клики проходят сквозь него)
; ---------------------------------------------------------------------------
InitHud() {
    global Hud
    sc := Max(0.75, A_ScreenHeight / 1080)       ; масштаб под любое разрешение
    fz := A_ScreenDPI / 96
    w := Round(340 * sc)
    pad := Round(14 * sc)
    fsT := Max(8, Round(12 * sc / fz))
    fsS := Max(7, Round(10 * sc / fz))
    hT := Round(24 * sc)
    hS := Round(22 * sc)
    bh := Max(2, Round(3 * sc))
    h := pad + hT + Round(2 * sc) + hS + pad + bh
    g := Gui("+AlwaysOnTop -Caption +ToolWindow +E0x20 +E0x08000000 -DPIScale")
    g.BackColor := "0E1013"
    g.MarginX := 0
    g.MarginY := 0
    g.SetFont("s" fsT " w700 c39FF14", "Segoe UI")
    tTitle := g.Add("Text", "x" pad " y" pad " w" (w - 2 * pad) " h" hT " Background0E1013 0x4000", "")
    g.SetFont("s" fsS " w400 c39FF14", "Segoe UI")
    tTime := g.Add("Text", "x" pad " y" (pad + hT + Round(2 * sc)) " w" (w - 2 * pad) " h" hS " Background0E1013 0x4000", "")
    by := h - bh
    g.Add("Text", "x0 y" by " w" w " h" bh " Background1A3324", "")
    bFill := g.Add("Text", "x0 y" by " w1 h" bh " Background39FF14", "")
    Hud := {g: g, title: tTitle, timer: tTime, bar: bFill, w: w, h: h
        , x: A_ScreenWidth - w - Round(26 * sc), y: A_ScreenHeight - h - Round(96 * sc), mode: "", last: ""}
    DwmRound(g.Hwnd)
    ApplyRound(g.Hwnd, w, h, Round(12 * sc))
}

HudSetMode(mode) {
    if Hud.mode = mode
        return
    Hud.mode := mode
    Hud.last := ""
    Hud.timer.SetFont(mode = "pause" ? "cFFD84D" : "c39FF14")
}

HudShow(title) {
    Hud.mode := ""
    Hud.last := ""
    Hud.title.Text := title
    HudSetMode("run")
    Hud.timer.Text := "Осталось: ..."
    Hud.bar.Move(, , 1)
    WinSetTransparent(0, "ahk_id " Hud.g.Hwnd)
    Hud.g.Show("NA x" Hud.x " y" Hud.y " w" Hud.w " h" Hud.h)
    FadeWin(Hud.g.Hwnd, 0, 235, 5, 10)
}

HudUpdate(remaining, total, mode := "run") {
    HudSetMode(mode)
    if mode = "pause"
        txt := "⏸ Пауза: нажмите [" PrettyHk(Cfg.keyResume) "] для продолжения"
    else
        txt := "Осталось: ~" Format("{:.1f}", Max(0, remaining) / 1000) " сек."
    if txt != Hud.last {
        Hud.timer.Text := txt
        Hud.last := txt
    }
    if mode != "pause" && total > 0
        Hud.bar.Move(, , Max(1, Round(Hud.w * (1 - Max(0, remaining) / total))))
}

HudEnd(txt, color) {
    Hud.mode := "end"
    Hud.timer.SetFont("c" color)
    Hud.timer.Text := txt
    Hud.bar.Move(, , Hud.w)
    Sleep(900)
    FadeWin(Hud.g.Hwnd, 235, 0, 8, 25)
    Hud.g.Hide()
    Hud.mode := ""
}

; ---------------------------------------------------------------------------
;  Вспомогательное
; ---------------------------------------------------------------------------
UriDecode(s) {
    if !InStr(s, "%")
        return s
    len := StrLen(s)
    bytes := Buffer(len + 1, 0)
    n := 0
    i := 1
    while i <= len {
        ch := SubStr(s, i, 1)
        if ch = "%" && i + 2 <= len {
            NumPut("UChar", Integer("0x" SubStr(s, i + 1, 2)), bytes, n)
            i += 3
        } else {
            NumPut("UChar", Ord(ch) & 0x7F, bytes, n)
            i += 1
        }
        n += 1
    }
    return StrGet(bytes, "UTF-8")
}

; ============================================================================
;  Интерфейс (HTML/CSS/JS). Читается из этого же файла между маркерами.
; ============================================================================
/*
@@BEGIN_HTML@@
<!DOCTYPE html>
<html lang="ru">
<head>
<meta charset="utf-8">
<title>Amazing Binder</title>
<style>
:root{--bg:#141519;--bg2:#101114;--card:#1C1E24;--line:#2B2F3A;--txt:#E8EAF0;--mut:#8A93A6;--acc:#B8A4FF;--ok:#3DF58A;--red:#FF4D5A;--yel:#FFC53D;--tut-surface:#161C21;--tut-sticker-backdrop:#191B22}
*{box-sizing:border-box}
html,body{margin:0;height:100%;overflow:hidden;background:var(--bg);color:var(--txt);font:13px/1.4 Inter,"Segoe UI",system-ui,sans-serif;user-select:none;-webkit-user-select:none;cursor:default}
input,textarea{user-select:text;-webkit-user-select:text;font:inherit;color:inherit}
::-webkit-scrollbar{width:8px;height:8px}
::-webkit-scrollbar-thumb{background:#ffffff1f;border-radius:8px}
::-webkit-scrollbar-thumb:hover{background:#ffffff36}
.app{position:fixed;inset:0;display:flex;flex-direction:column;border-radius:12px;overflow:hidden;background:var(--bg);transition:opacity .2s ease,transform .22s cubic-bezier(.2,.8,.2,1)}
.app.out{opacity:0;transform:scale(.975) translateY(8px)}
.tb{height:42px;flex:none;display:flex;align-items:center;position:relative;background:var(--bg2);border-bottom:1px solid var(--line)}
.brand{position:absolute;left:50%;transform:translateX(-50%);z-index:0;display:flex;align-items:center;gap:9px;padding-left:0;font-weight:700;font-size:14px;white-space:nowrap;pointer-events:none}
.brand i{width:9px;height:9px;border-radius:50%;background:var(--acc);box-shadow:0 0 12px var(--acc)}
.brand small{color:var(--mut);font-weight:500;font-size:12px;margin-left:4px}
.sp{flex:1;height:100%}

.nav-trigger,.helpbtn{position:relative;z-index:1;height:30px;flex:none;display:flex;align-items:center;gap:8px;padding:0 11px;margin-left:10px;border:1px solid #ffffff12;border-radius:9px;background:#ffffff0a;color:#cbd1de;cursor:pointer;transition:background .16s,border-color .16s,color .16s,transform .16s}
.nav-trigger:hover,.helpbtn:hover{background:#ffffff14;border-color:#ffffff24;color:#fff}
.nav-trigger:active,.helpbtn:active{transform:scale(.97)}
.nav-trigger .arr{display:flex;transition:transform .28s cubic-bezier(.2,.8,.2,1)}
.nav-trigger.open .arr{transform:rotate(180deg)}
.helpbtn{margin-left:0;margin-right:10px;color:var(--acc);border-color:color-mix(in srgb,var(--acc) 25%,transparent);background:color-mix(in srgb,var(--acc) 8%,transparent)}
.helpbtn:hover{background:color-mix(in srgb,var(--acc) 16%,transparent);border-color:color-mix(in srgb,var(--acc) 45%,transparent)}
#nav-toggle[hidden]{display:none}
.profbtn{position:relative;z-index:1}
.wb{z-index:1}
.pill{height:28px;padding:0 12px;margin-right:8px;border-radius:8px;display:flex;align-items:center;color:#c6ccd9;background:#ffffff0a;cursor:pointer;transition:background .15s,color .15s}
.pill:hover{background:#ffffff1a;color:#fff}
.wb{width:46px;height:100%;display:grid;place-items:center;color:#aab1c0;cursor:pointer;position:relative;transition:background .15s,color .15s;font-size:15px}
.wb:hover{background:#ffffff12;color:#fff}
.wb.x{width:52px;overflow:hidden}
.wb.x::before{content:"";position:absolute;inset:0;opacity:0;transition:opacity .15s;background:radial-gradient(circle 64px at var(--mx,50%) var(--my,50%),#ff7b82 0,#e5484d 38%,#c42b1c 80%)}
.wb.x:hover::before{opacity:1}
.wb.x:hover{color:#fff}
.wb.x b{position:relative;font-weight:400}
.main{flex:1;display:flex;min-height:0}
.side{width:200px;flex:none;background:var(--bg2);border-right:1px solid var(--line);padding:12px 10px;display:flex;flex-direction:column;min-height:0}
.col2{width:280px;flex:none;border-right:1px solid var(--line);padding:12px 10px;display:flex;flex-direction:column;min-height:0}
.bind-search{display:flex;gap:6px;align-items:center;padding:0 0 8px;flex:none}
.bind-search .in{height:33px;width:100%;font-size:12px;padding:6px 9px}
.bind-search .ib{background:#ffffff0a;flex:none}
.bind-search .ib:hover{background:#ffffff18}
.srctag{font-size:10px;color:var(--acc);margin:2px 0 0;opacity:.9;white-space:nowrap;overflow:hidden;text-overflow:ellipsis}
.col3{flex:1;min-width:0;padding:12px 14px;display:flex;flex-direction:column;gap:10px;min-height:0}
.h{display:flex;align-items:center;justify-content:space-between;font-size:12px;font-weight:600;color:var(--mut);padding:2px 6px 8px}
.ib{width:24px;height:24px;display:grid;place-items:center;border-radius:7px;cursor:pointer;color:#aab1c0;transition:background .15s,color .15s;font-size:13px;flex:none}
.ib:hover{background:#ffffff18;color:#fff}
.ib.add{background:color-mix(in srgb,var(--acc) 13%,transparent);color:var(--acc);font-size:16px}
.ib.add:hover{background:color-mix(in srgb,var(--acc) 24%,transparent)}
.list{overflow:auto;flex:1;display:flex;flex-direction:column;gap:6px;padding-right:2px;min-height:0}
.tag{padding:8px 8px 8px 12px;border-radius:9px;cursor:pointer;display:flex;align-items:center;gap:6px;color:#c9cfdb;transition:background .15s}
.tag:hover{background:#ffffff0d}
.tag.on{background:color-mix(in srgb,var(--acc) 11%,transparent);color:#fff;box-shadow:inset 2px 0 0 var(--acc)}
.tag .tn{flex:1;overflow:hidden;text-overflow:ellipsis;white-space:nowrap}
.tag .n{font-size:11px;color:var(--mut);min-width:14px;text-align:right}
.tag .ib{opacity:0;width:22px;height:22px;font-size:12px}
.tag:hover .ib{opacity:.85}
.keys{margin-top:10px;padding:10px 6px 0;border-top:1px solid var(--line);color:var(--mut);font-size:12px;display:flex;flex-direction:column;gap:6px}
kbd{display:inline-block;min-width:34px;text-align:center;padding:1px 6px;margin-right:6px;border-radius:5px;background:#ffffff12;border:1px solid #ffffff14;color:#dfe3ec;font:600 11px Consolas,monospace}
.sc{padding:10px 11px;border-radius:11px;background:var(--card);border:1px solid transparent;cursor:pointer;transition:border-color .15s,background .15s}
.sc:hover{border-color:#ffffff1c}
.sc.on{border-color:var(--acc);background:color-mix(in srgb,var(--acc) 9%,var(--card))}
.sc .r1{display:flex;align-items:center;gap:4px}
.sc .nm{flex:1;font-weight:600;overflow:hidden;text-overflow:ellipsis;white-space:nowrap}
.sc .pv{color:var(--mut);font-size:12px;margin:3px 0 8px;overflow:hidden;text-overflow:ellipsis;white-space:nowrap}
.sc .r2{display:flex;align-items:center;gap:6px}
.kb{flex:1;padding:5px 9px;border-radius:8px;background:#ffffff0d;color:#c6ccd9;font-size:12px;text-align:center;transition:background .15s,color .15s}
.kb:hover{background:#ffffff1a;color:#fff}
.kb.has{background:color-mix(in srgb,var(--acc) 12%,transparent);color:var(--acc);font-weight:600}
.kb.cap{background:var(--acc);color:#17122b;font-weight:600;animation:blink 1s infinite}
@keyframes blink{50%{opacity:.7}}
.empty{color:var(--mut);padding:14px 8px;font-size:12px}
.in{background:#14161b;border:1px solid var(--line);color:var(--txt);border-radius:8px;padding:8px 10px;outline:none;transition:border-color .15s;min-width:0}
.in:focus{border-color:var(--acc)}
.in.sm{width:70px;padding:4px 6px}
.in:disabled{opacity:.5}
.btn{padding:7px 13px;border-radius:8px;background:#ffffff0f;color:#dfe3ec;cursor:pointer;transition:background .15s,filter .15s;display:inline-flex;align-items:center;gap:6px;white-space:nowrap}
.btn:hover{background:#ffffff1d}
.btn.pri{background:var(--acc);color:#17122b;font-weight:600}
.btn.pri:hover{filter:brightness(1.08)}
.btn.dng{background:#ff4d5a26;color:#ff9aa1}
.r1x{display:flex;gap:10px}
.r1x .in{flex:1;font-weight:600;font-size:14px}
.bar{display:flex;flex-wrap:wrap;gap:6px;align-items:center}
.cmd{display:flex;align-items:center;gap:6px;padding:0 10px 0 6px;height:30px;border-radius:8px;background:var(--card);border:1px solid var(--line);cursor:pointer;transition:border-color .15s,background .15s}
.cmd:hover{border-color:#ffffff30;background:#23262e}
.cmd .cn{font-weight:600}
.cmd .cx{color:var(--mut);padding:0 2px;font-size:14px}
.cmd .cx:hover{color:var(--red)}
.cmd .u{color:var(--mut);font-size:12px}
.cmd.ctl{cursor:default;padding-left:10px}
.cmd.add{padding:0 12px;color:var(--acc);font-weight:600}
.mini{padding:3px 8px;border-radius:6px;background:#ffffff12;cursor:pointer;font-size:12px;transition:background .15s}
.mini:hover{background:#ffffff26}
input[type=color]{width:20px;height:20px;padding:0;border:0;background:none;cursor:pointer;border-radius:50%;flex:none}
input[type=color]::-webkit-color-swatch-wrapper{padding:0}
input[type=color]::-webkit-color-swatch{border:2px solid #ffffff33;border-radius:50%}
.ed{position:relative;flex:1 1 0;min-height:140px;background:var(--card);border:1px solid var(--line);border-radius:12px;overflow:hidden;transition:border-color .15s}
.ed:focus-within{border-color:color-mix(in srgb,var(--acc) 47%,transparent)}
.ed pre,.ed textarea{position:absolute;inset:0;margin:0;padding:12px 14px;font:14px/1.6 "Cascadia Mono",Consolas,monospace;white-space:pre-wrap;overflow-wrap:break-word;word-break:break-word;border:0;letter-spacing:0;tab-size:4}
.ed pre{pointer-events:none;overflow:hidden;color:#fff}
.ed textarea{background:transparent;color:transparent;caret-color:#fff;resize:none;outline:none;z-index:2;overflow:auto}
.ed textarea::selection{background:color-mix(in srgb,var(--acc) 33%,transparent)}
.ed textarea::placeholder{color:#5d6577}
.ed textarea::-webkit-scrollbar,.ed pre::-webkit-scrollbar{width:0}
.t-time{color:var(--yel)}
.t-pause{color:#5CE1E6}
.t-id{color:var(--ok)}
.er{text-decoration-line:underline;text-decoration-style:wavy;text-decoration-skip-ink:none;text-underline-offset:3px}
.er-r{text-decoration-color:var(--red)}
.er-y{text-decoration-color:var(--yel)}
.er-t{text-decoration-color:#FF8A1F;background:linear-gradient(90deg,#ffc53d33,#ff4d5a33);border-radius:3px}
.pvbox{flex:1 1 0;min-height:130px;display:flex;flex-direction:column;min-height:0}
.pvbox .h{padding-bottom:6px}
.tid{display:flex;align-items:center;gap:6px;font-weight:400}
.chat{flex:1;min-height:0;overflow:auto;background:linear-gradient(180deg,#0e1218,#090b0f);border:1px solid var(--line);border-radius:12px;padding:10px 12px;font:700 13px/1.45 Arial,Helvetica,sans-serif;text-shadow:-1px -1px 0 #000,1px -1px 0 #000,-1px 1px 0 #000,1px 1px 0 #000;user-select:text;-webkit-user-select:text}
.cl{white-space:pre-wrap;word-break:break-all}
.cl .cut{color:#ff3b3b;text-decoration:line-through;text-shadow:none}
.cl .wr{color:var(--yel);font:600 11px "Segoe UI",sans-serif;margin-left:8px;text-shadow:none}
.gap{font:600 11px "Segoe UI",sans-serif;color:#7d8699;text-shadow:none;padding:2px 0 2px 6px}
.gap.p{color:#5CE1E6}
.pvf{padding:6px 6px 0;color:var(--mut);font-size:12px}
.tip{position:fixed;z-index:60;max-width:340px;padding:10px 12px;border-radius:10px;background:#0b0c0ff2;border:1px solid #363b4a;box-shadow:0 10px 30px #0009;font-size:12px;pointer-events:none;opacity:0;transform:translateY(4px);transition:opacity .15s,transform .15s}
.tip.on{opacity:1;transform:none}
.tip b{display:block;margin-bottom:3px;font-size:13px}
.tip.r b{color:#ff8b94}
.tip.y b{color:#ffd166}
.tip.t b{color:#ff9a4d}
.tip code{display:block;margin-top:6px;padding:6px 8px;border-radius:6px;background:#ffffff0d;font:12px Consolas,monospace;color:#d8dbe4;white-space:pre-wrap}
.toast{position:fixed;left:50%;bottom:20px;z-index:70;transform:translate(-50%,14px);max-width:80vw;padding:9px 16px;border-radius:10px;background:#23262e;border:1px solid #3a4052;box-shadow:0 10px 30px #0009;opacity:0;pointer-events:none;transition:opacity .2s,transform .2s}
.toast.on{opacity:1;transform:translate(-50%,0)}
.mask{position:fixed;inset:0;z-index:40;background:#0009;display:grid;place-items:center;opacity:0;transition:opacity .18s}
.mask.on{opacity:1}
.dlg{width:min(480px,92vw);max-height:88vh;overflow:auto;background:var(--card);border:1px solid #363b4a;border-radius:14px;padding:18px;transform:translateY(8px) scale(.98);transition:transform .2s}
.mask.on .dlg{transform:none}
.dlg h3{margin:0 0 12px;font-size:15px}
.dlg .row{display:flex;align-items:center;gap:10px;margin:9px 0}
.dlg .row label{width:190px;flex:none;color:#c6ccd9}
.dlg .gx{display:flex;gap:8px;flex:1}
.dlg .hint{color:var(--mut);font-size:12px;margin-top:10px}
.da{display:flex;justify-content:flex-end;gap:8px;margin-top:16px}
.tut{position:fixed;z-index:58;display:none;left:12px;top:12px;width:min(456px,calc(100vw - 24px));max-height:min(76vh,560px);flex-direction:column;overflow:hidden;padding:11px 13px 12px;background:#161C21;border:1px solid #59607888;border-radius:16px;box-shadow:0 18px 56px #000b,0 1px 0 #ffffff12 inset;opacity:0;transform:scale(.97);transform-origin:center;transition:left .56s cubic-bezier(.2,.78,.22,1),top .56s cubic-bezier(.2,.78,.22,1),width .42s cubic-bezier(.2,.78,.22,1),opacity .28s,transform .3s cubic-bezier(.2,.8,.2,1);}
.tut.on{display:flex;opacity:1;transform:scale(1)}
.tut.prep{display:flex;opacity:0;pointer-events:none;transform:scale(1);transition:none!important}
.tut.liquid-collapse{opacity:1;transform:scale(1);filter:none;transition:none!important}
.tut.content-pending .tut-top,.tut.content-pending .tut-main{opacity:0;transform:translateY(7px)}
.tut.content-ready .tut-top,.tut.content-ready .tut-main{opacity:1;transform:none;transition:opacity .58s ease,transform .68s cubic-bezier(.18,.75,.22,1)}
.tut[data-layout="tall"]{width:min(372px,calc(100vw - 24px))}
.tut[data-layout="tall"] .tut-main{grid-template-columns:78px minmax(0,1fr);gap:8px;align-items:start}
.tut[data-layout="tall"] #tut-sticker{width:88px;height:88px}
.tut[data-layout="tall"] .tut-figure{min-height:90px}
.tut-cancel-locked{opacity:.35!important;pointer-events:none!important;filter:saturate(.25)}
.tut-top{display:flex;align-items:center;gap:8px;min-height:31px;margin-bottom:8px}
.tut-top .tabs{display:flex;gap:4px;flex:1;min-width:0}
.tut-top .tab{padding:5px 10px;border-radius:8px;cursor:pointer;color:var(--mut);font-size:11px;transition:background .15s,color .15s;white-space:nowrap}
.tut-top .tab:hover{color:#fff}
.tut-top .tab.on{background:color-mix(in srgb,var(--acc) 15%,transparent);color:var(--acc);font-weight:650}
.tut-top #tut-x{flex:none}
.tut-main{display:grid;grid-template-columns:104px minmax(0,1fr);gap:12px;min-height:0;align-items:center}
.tut-figure{position:relative;display:flex;align-items:center;justify-content:center;min-height:112px;align-self:stretch;overflow:visible;background:#191B22;border-radius:14px}.tut-figure::before{content:"";position:absolute;inset:5px;border-radius:12px;background:#191B22;z-index:0}
#tut-sticker{position:relative;z-index:1;display:block;width:116px;height:116px;max-width:100%;object-fit:contain;opacity:0;transform:translateY(7px) rotate(-4deg) scale(.96);transition:opacity .22s,transform .28s cubic-bezier(.2,.8,.2,1);filter:drop-shadow(0 5px 4px #0009);}
#tut-sticker.ready{opacity:1;transform:translateY(0) rotate(-3deg) scale(1)}
.tut-content{min-width:0;min-height:0;display:flex;flex-direction:column}
.tutb{min-width:0;max-height:calc(min(76vh,560px) - 62px);overflow:auto;padding:2px 3px 2px 0;scrollbar-width:thin;scrollbar-color:#555b6b transparent}
.gs .gn{color:var(--mut);font-size:11px;letter-spacing:.02em;margin-bottom:5px}
.gs h4{margin:0 0 6px;font-size:16px;line-height:1.25;color:#f0f1f7}
.gs p{margin:0;color:#c6ccd9;line-height:1.5;font-size:12px;max-width:58ch}
.gs .gextra{margin-top:8px;padding:8px 9px;border-radius:9px;background:#ffffff08;border:1px solid #ffffff0d;color:#aeb6c7;font-size:11px;line-height:1.45}
.gnav{display:flex;justify-content:flex-end;align-items:center;gap:7px;margin-top:12px}
.gnav .btn{font-size:11px;padding:6px 11px}
.gnav .gnav-spacer{margin-right:auto;color:var(--mut);font-size:10px}
.tut-veil{position:fixed;inset:0;z-index:41;width:100%;height:100%;pointer-events:none;opacity:0;display:none;transition:opacity .22s}
.tut-veil path{pointer-events:none}
.tut-veil.on{opacity:1;display:block;pointer-events:none}
.mask.tut-layer{z-index:56;background:transparent;pointer-events:none}
.mask.tut-layer .dlg{pointer-events:auto}
.tut-focus{outline:2px solid var(--acc)!important;outline-offset:3px!important;box-shadow:0 0 0 6px color-mix(in srgb,var(--acc) 16%,transparent),0 0 24px color-mix(in srgb,var(--acc) 28%,transparent)!important;border-radius:8px;animation:tutFocusPulse 1.65s ease-in-out infinite}
@keyframes tutFocusPulse{0%,100%{outline-offset:3px}50%{outline-offset:6px}}
.tut-cursor{position:fixed;z-index:57;left:0;top:0;width:16px;height:20px;pointer-events:none;opacity:0;transform:translate(-2px,-2px) scale(.92);filter:drop-shadow(0 2px 3px #0009);transition:opacity .22s ease,transform .22s cubic-bezier(.2,.8,.2,1)}
.tut-cursor svg{display:block;width:16px;height:20px}
.tut-cursor.on{opacity:1;transform:translate(0,0) scale(1)}
.tut-cursor.down{transform:translate(0,1px) scale(.88)}
.tut-cursor span{position:absolute;width:11px;height:11px;border:1.5px solid #e6dcff;border-radius:50%;left:7px;top:8px;opacity:0;transform:scale(.2)}
.tut-cursor.down span{animation:tutClickRing .58s ease-out}
@keyframes tutClickRing{0%{opacity:.85;transform:scale(.2)}100%{opacity:0;transform:scale(2.2)}}
.tut-liquid{position:fixed;z-index:63;display:none;inset:0;width:100vw;height:100vh;overflow:visible;pointer-events:none}
.tut-liquid.on{display:block}
#tut-liquid-body{fill:#161C21;filter:none}
#tut-liquid-particles{fill:#161C21;filter:url(#tut-liquid-goo)}
.tut-cursor,.tut-liquid{will-change:transform,opacity}
.tutorial-source-hidden{visibility:hidden!important;pointer-events:none!important}
#tut-demo-stage{position:fixed;inset:0;z-index:30;overflow:hidden;background:transparent;pointer-events:none;opacity:0;transition:opacity .55s ease}
#tut-demo-stage.on{opacity:1}
#tut-demo-stage>.app{position:absolute!important;inset:0!important;pointer-events:none!important;visibility:visible!important;opacity:1!important;filter:none!important;}
#tut-demo-stage *{pointer-events:none!important}
[data-tut-mirror-copy="1"]{pointer-events:none!important}
.tut-interface-pending .tut-top,.tut-interface-pending .tut-main{opacity:0!important;visibility:hidden!important;pointer-events:none!important}
.tut-interface-ready .tut-top,.tut-interface-ready .tut-main{opacity:1;visibility:visible;pointer-events:auto;transition:opacity .65s ease,transform .65s cubic-bezier(.2,.8,.2,1)}
.tut-interface-pending .gnav{opacity:0!important;pointer-events:none!important}
.tut-interface-ready .gnav{opacity:1;pointer-events:auto;transition:opacity .45s ease .18s,transform .45s cubic-bezier(.2,.8,.2,1) .18s}
.tut-tour-clock{min-width:42px;padding:5px 8px;border-radius:8px;background:#ffffff0b;border:1px solid #ffffff13;color:#cbd2df;font:11px Consolas,monospace;text-align:center}
.tut.tut-bubble-shell{display:flex!important;width:44px!important;height:44px!important;min-height:44px!important;max-height:44px!important;padding:0!important;border:0!important;background:transparent!important;box-shadow:none!important;overflow:hidden!important;visibility:hidden!important;opacity:0!important;pointer-events:none!important}
.tut.tut-bubble-shell>*{display:none!important}
#tut-loader{position:fixed;inset:0;z-index:94;display:none;align-items:center;justify-content:center;flex-direction:column;gap:12px;background:#141519;color:#c8ceda;font-size:12px;letter-spacing:.02em;opacity:0;transition:opacity .6s ease;pointer-events:auto}
#tut-loader.on{display:flex;opacity:1}
#tut-loader .spin{width:28px;height:28px;border-width:3px;border-color:#ffffff20;border-top-color:#b8a4ff;box-shadow:0 0 22px #b8a4ff2a}
#tut-final-shield{position:fixed;inset:0;z-index:93;background:transparent;display:none;pointer-events:auto}
.tut-recovery{display:none;flex-direction:column;gap:5px;margin-top:8px;width:100%;position:relative;z-index:2}
.tut-recovery.on{display:flex}
.tut-recovery .btn{font-size:10px;padding:5px 7px;justify-content:center;white-space:nowrap}
.tut-recovery .msg{color:#d7c8a7;font-size:10px;line-height:1.35;text-align:center}
.tut-exit-shade{position:fixed;inset:0;z-index:100;display:grid;place-items:center;background:#050609c9;backdrop-filter:blur(5px);pointer-events:auto;padding:16px}
.tut-exit-box{width:min(440px,94vw);display:grid;grid-template-columns:112px 1fr;gap:14px;align-items:center;background:#161C21;border:1px solid #ffffff22;border-radius:16px;padding:16px;box-shadow:0 24px 70px #000d}
.tut-exit-box img{width:112px;height:112px;object-fit:contain;filter:drop-shadow(0 4px 5px #0008)}
.tut-exit-box h3{margin:0 0 6px;font-size:15px}.tut-exit-box p{margin:0;color:#b9c1d0;font-size:12px;line-height:1.5}
.tut-exit-actions{grid-column:1/-1;display:flex;justify-content:flex-end;gap:8px}
.tut-exit-actions .btn{font-size:12px;padding:8px 13px}
.tut-controls-pop .ni,.tut-controls-pop .wb,.tut-controls-pop .profbtn,.tut-controls-pop .nav-trigger,.tut-controls-pop .helpbtn{animation:tutControlPop .42s cubic-bezier(.18,.85,.25,1) both;animation-delay:calc(var(--pop-i,0)*55ms)}
@keyframes tutControlPop{0%{opacity:0;transform:translateY(8px) scale(.96)}100%{opacity:1;transform:translateY(0) scale(1)}}

@media(max-width:620px){.tut{width:min(380px,calc(100vw - 16px));max-height:72vh;padding:9px}.tut-main{grid-template-columns:76px minmax(0,1fr);gap:8px}.tut-figure{min-height:88px}#tut-sticker{width:88px;height:88px}.tutb{max-height:calc(72vh - 56px)}}
@media(prefers-reduced-motion:reduce){.tut,.tut-veil,#tut-sticker,.tut-focus{transition:none!important;animation:none!important}}
.rc{padding:10px 12px;border-radius:10px;background:var(--card);margin-bottom:8px}
.rc b{font-size:14px}
.rc p{margin:3px 0 6px;color:#c6ccd9}
.rc .ok,.rc .bad{font:12px Consolas,monospace;padding:4px 8px;border-radius:6px;margin-top:4px;user-select:text}
.rc .ok{background:#3df58a14;color:#8ff5b8}
.rc .bad{background:#ff4d5a14;color:#ff9aa1}
.srv{margin:0;padding:0 0 0 18px;color:#c6ccd9;line-height:1.55}
.srv li{margin-bottom:6px}
.dlg.wide{width:min(640px,94vw)}
.sec{margin:16px 0 2px;font-weight:600;font-size:12px;color:var(--mut)}
.sfile{flex:1;min-width:0;overflow:hidden;text-overflow:ellipsis;white-space:nowrap;color:#c6ccd9;align-self:center}
.lg-card{padding:10px 12px;border-radius:10px;background:#14161b;margin-bottom:8px}
.lg-head{display:flex;align-items:baseline;gap:10px;margin-bottom:4px}
.lg-head b{font-size:14px;color:var(--acc)}
.lg-head span{color:var(--mut);font-size:12px}
.lg-card ul{margin:0;padding-left:18px;color:#c6ccd9;line-height:1.5}
.lg-card li{margin-bottom:3px}
.lg-pg{display:flex;align-items:center;justify-content:center;gap:6px;margin-top:10px;flex-wrap:wrap}
.lg-pg .btn{padding:4px 11px}
.lg-pg .btn.on{background:var(--acc);color:#17122b;font-weight:600}
.ico{display:inline-flex;flex:none;align-items:center;justify-content:center}
.ico svg{display:block}
.brand .logo{color:var(--acc)}
.shell{flex:1;display:flex;flex-direction:column;min-height:0;min-width:0;position:relative}
.nav{width:100%;height:auto;max-height:0;flex:none;display:flex;flex-direction:row;align-items:center;justify-content:flex-start;gap:9px;padding:0 14px;background:var(--bg2);border-bottom:1px solid transparent;opacity:0;transform:translateY(-9px);overflow:hidden;pointer-events:none;transition:max-height .34s cubic-bezier(.2,.8,.2,1),padding .28s ease,opacity .22s ease,transform .32s cubic-bezier(.2,.8,.2,1),border-color .2s}
.nav.open{max-height:82px;padding:10px 14px;opacity:1;transform:none;border-bottom-color:var(--line);pointer-events:auto}
.ni{display:flex;align-items:center;justify-content:flex-start;gap:8px;min-width:118px;min-height:36px;padding:7px 11px;border:1px solid #ffffff0b;border-radius:10px;background:#ffffff06;cursor:pointer;color:#c3c9d6;transition:background .15s,color .15s,border-color .15s,transform .15s;white-space:nowrap;flex:none}
.ni:hover{background:#ffffff11;border-color:#ffffff1a;color:#fff;transform:translateY(-1px)}
.ni.on{background:color-mix(in srgb,var(--acc) 16%,transparent);border-color:color-mix(in srgb,var(--acc) 28%,transparent);color:#fff}
.ni.on .ico{color:var(--acc)}
.nav.open .ni{animation:navButtonIn .42s cubic-bezier(.16,1,.3,1) both;animation-delay:var(--nav-delay,0ms)}
.nav .ni:nth-child(1){--nav-delay:25ms}.nav .ni:nth-child(2){--nav-delay:95ms}.nav .ni:nth-child(3){--nav-delay:165ms}.nav .ni:nth-child(4){--nav-delay:235ms}
@keyframes navButtonIn{from{opacity:0;transform:translateY(-12px) scale(.88);filter:blur(2px)}to{opacity:1;transform:none;filter:none}}
#app[data-nav-mode="topbar"] .nav{max-height:76px;padding:8px 14px;opacity:1;transform:none;border-bottom-color:var(--line);overflow:visible;pointer-events:auto}
#app[data-nav-mode="topbar"] .nav .ni{animation:none}
#app[data-nav-align="center"][data-nav-mode="dynamic"] .nav,#app[data-nav-align="center"][data-nav-mode="topbar"] .nav{justify-content:center}
#app[data-nav-align="right"][data-nav-mode="dynamic"] .nav,#app[data-nav-align="right"][data-nav-mode="topbar"] .nav{justify-content:flex-end}
#app[data-nav-size="standard"] .nav .ni{min-width:132px;min-height:42px;padding:9px 14px;gap:10px;border-radius:12px}
#app[data-nav-size="compact"] .nav .ni{min-width:118px;min-height:36px;padding:7px 11px;gap:8px;border-radius:10px}
#app[data-nav-mode="sidebar"] .shell{flex-direction:row}
#app[data-nav-mode="sidebar"] .nav{width:184px;max-height:none;height:auto;min-height:0;flex-direction:column;align-items:stretch;justify-content:flex-start;padding:14px 10px;gap:4px;opacity:1;transform:none;overflow:auto;pointer-events:auto;border-bottom:0;border-right:1px solid var(--line)}
#app[data-nav-mode="sidebar"] .nav .ni{width:100%;min-width:0;min-height:40px;flex:none;animation:none}
#app[data-nav-mode="sidebar"] .pages{flex:1;min-width:0}
#app[data-nav-mode="sidebar-compact"] .shell{flex-direction:row}
#app[data-nav-mode="sidebar-compact"] .nav{width:66px;max-height:none;height:auto;min-height:0;flex-direction:column;align-items:center;justify-content:flex-start;padding:12px 7px;gap:7px;opacity:1;transform:none;overflow:auto;pointer-events:auto;border-bottom:0;border-right:1px solid var(--line)}
#app[data-nav-mode="sidebar-compact"] .nav .ni{width:44px;min-width:44px;min-height:44px;max-width:44px;flex:none;justify-content:center;padding:0;gap:0;border-radius:12px;animation:none}
#app[data-nav-mode="sidebar-compact"] .nav .ni .lbl{display:none}
#app[data-nav-mode="sidebar-compact"] .pages{flex:1;min-width:0}
.pages{flex:1;min-width:0;min-height:0;display:flex}
@media(max-width:900px){.nav.open{max-height:128px;flex-wrap:wrap;justify-content:center;gap:6px}.nav .ni{min-width:calc(50% - 6px);min-height:38px;padding:7px 10px}#app[data-nav-mode="topbar"] .nav{max-height:128px;flex-wrap:wrap;justify-content:center}#app[data-nav-mode="sidebar"] .nav{width:64px;padding:10px 6px}#app[data-nav-mode="sidebar"] .nav .ni{justify-content:center;padding:9px 0}#app[data-nav-mode="sidebar"] .nav .ni .lbl{display:none}#app[data-nav-mode="sidebar-compact"] .nav{width:58px;padding:9px 5px}#app[data-nav-mode="sidebar-compact"] .nav .ni{width:42px;min-width:42px;min-height:42px;max-width:42px;padding:0}}
@media(prefers-reduced-motion:reduce){.nav,.nav .ni,.nav-trigger,.helpbtn{transition:none!important;animation:none!important}}
.page{display:none;flex:1;min-width:0;min-height:0}
.page.on{display:flex}
#p-set,#p-log,#p-rules{flex-direction:column}
.pg-head{padding:22px 32px 6px;flex:none}
.pg-head h1{margin:0 0 12px;font-size:22px}
.sub2{color:var(--mut);font-size:12px;margin:-6px 0 8px}
.pg-scroll{flex:1;overflow:auto;padding:10px 32px 20px}
.pg-scroll>*{max-width:780px}
.chips{display:flex;gap:6px;flex-wrap:wrap}
.chip{display:flex;align-items:center;gap:8px;padding:8px 14px;border-radius:999px;background:#ffffff0a;color:#c3c9d6;cursor:pointer;transition:background .15s,color .15s}
.chip:hover{background:#ffffff14;color:#fff}
.chip.on{background:color-mix(in srgb,var(--acc) 20%,transparent);color:#fff}
.chip.on .ico{color:var(--acc)}
.card{background:var(--card);border-radius:20px;padding:18px 22px;margin-bottom:14px;border:1px solid #ffffff0a}
.card h3{margin:0 0 4px;font-size:15px}
.card .sub{color:var(--mut);font-size:12px;margin-bottom:6px;line-height:1.5}
.srow{margin:16px 0 0}
.srow>label{display:block;font-size:12px;color:var(--mut);margin-bottom:7px}
.srow .rr{display:flex;gap:8px;align-items:center;flex-wrap:wrap}
.shint{color:var(--mut);font-size:12px;margin-top:6px;line-height:1.5}
.savebar{flex:none;display:flex;align-items:center;justify-content:flex-end;gap:10px;padding:12px 32px;border-top:1px solid var(--line);background:var(--bg2)}
.savebar.center{justify-content:center;flex-wrap:wrap}
.dirty{margin-right:auto;color:var(--yel);font-size:12px}
.btn.off{opacity:.45}
.tg{position:relative;display:inline-flex;align-items:center;gap:10px;cursor:pointer}
.tg input{position:absolute;opacity:0;pointer-events:none}
.sw{width:42px;height:24px;border-radius:12px;background:#3a3f4b;position:relative;transition:background .18s;flex:none}
.sw::after{content:"";position:absolute;left:3px;top:3px;width:18px;height:18px;border-radius:50%;background:#e8eaf0;transition:transform .18s,background .18s}
.tg input:checked+.sw{background:var(--acc)}
.tg input:checked+.sw::after{transform:translateX(18px);background:#17122b}
.tv{font-size:12px;color:#c6ccd9;min-width:34px}
.sws{display:flex;gap:10px;flex-wrap:wrap}
.swatch{width:30px;height:30px;border-radius:50%;cursor:pointer;border:2px solid transparent;transition:transform .15s,border-color .15s}
.swatch:hover{transform:scale(1.1)}
.swatch.on{border-color:#fff}
.badge{background:color-mix(in srgb,var(--acc) 22%,transparent);color:var(--acc);padding:2px 11px;border-radius:999px;font-weight:600;font-size:12px}
.lgl{margin:6px 0 0;padding-left:18px;color:#c6ccd9;line-height:1.55}
.lgl li{margin-bottom:6px}
.lgl li.log-item{list-style:none;margin-left:-18px;padding:6px 9px;border-left:3px solid transparent;border-radius:0 7px 7px 0;display:flex;gap:8px;align-items:flex-start}
.log-kind{flex:none;font-size:9px;font-weight:800;letter-spacing:.04em;padding:2px 5px;border-radius:4px;margin-top:1px}
.log-item.added{border-left-color:#35c77b;background:#35c77b0d;color:#a8efc5}
.log-kind.added{background:#35c77b20;color:#73e5a1}
.log-item.removed{border-left-color:#f05b66;background:#f05b660d;color:#ffb1b7}
.log-kind.removed{background:#f05b6620;color:#ff858e}
.log-item.fixed{border-left-color:#5795ee;background:#5795ee0d;color:#b9d3ff}
.log-kind.fixed{background:#5795ee20;color:#91baff}
.log-legend{display:flex;gap:8px;flex-wrap:wrap;margin-bottom:12px}
.log-legend span{font-size:10px;font-weight:700;padding:3px 8px;border-radius:999px}
.log-legend .added{background:#35c77b20;color:#73e5a1}
.log-legend .removed{background:#f05b6620;color:#ff858e}
.log-legend .fixed{background:#5795ee20;color:#91baff}
.cmd .cn{display:inline-flex;align-items:center;gap:6px}
.sc{border-radius:14px}
.t-var{color:var(--ok)}
.in.cap{border-color:var(--acc);color:var(--acc)}
.in[readonly]{cursor:pointer}
.profbtn{display:flex;align-items:center;gap:8px;margin-left:14px;padding:5px 11px;border-radius:999px;background:#ffffff0a;color:#d5dae5;cursor:pointer;transition:background .15s,color .15s;font-size:12px;max-width:260px}
.profbtn:hover{background:#ffffff16;color:#fff}
.profbtn #prof-name{overflow:hidden;text-overflow:ellipsis;white-space:nowrap}
.pdot{width:10px;height:10px;border-radius:50%;flex:none;background:var(--acc)}
.profback{position:absolute;left:0;right:0;top:42px;bottom:0;z-index:34;display:none}
.profback.on{display:block}
.profbar{position:absolute;top:42px;left:12px;right:12px;z-index:35;max-height:0;opacity:0;overflow:hidden;pointer-events:none;background:var(--card);border:1px solid #ffffff14;border-top:0;border-radius:0 0 18px 18px;box-shadow:0 18px 40px #000a;transition:max-height .25s ease,opacity .2s ease}
.profbar.open{max-height:240px;opacity:1;pointer-events:auto;overflow:auto}
.profgrid{display:flex;flex-wrap:wrap;gap:10px;padding:14px}
.pcard{display:flex;align-items:center;gap:10px;min-width:190px;padding:10px 14px;border-radius:14px;background:#ffffff0a;cursor:pointer;opacity:0;transform:translateY(-8px);transition:opacity .2s ease,transform .2s ease,background .15s;transition-delay:0ms}
.profbar.open .pcard{opacity:1;transform:none;transition-delay:calc(var(--i)*40ms),calc(var(--i)*40ms),0ms}
.pcard:hover{background:#ffffff16}
.pcard.act{background:color-mix(in srgb,var(--acc) 16%,transparent);box-shadow:inset 0 0 0 1px color-mix(in srgb,var(--acc) 45%,transparent)}
.pcard.act .ico{color:var(--acc);margin-left:auto}
.pcard.add{color:var(--acc);justify-content:center;border:1px dashed color-mix(in srgb,var(--acc) 45%,transparent);background:transparent}
.pinfo{min-width:0}
.pname{font-weight:600;overflow:hidden;text-overflow:ellipsis;white-space:nowrap;max-width:170px}
.pcnt{font-size:11px;color:var(--mut)}
.ctxm{position:absolute;z-index:38;min-width:170px;padding:6px;border-radius:12px;background:#1d2026;border:1px solid #ffffff1a;box-shadow:0 14px 34px #000b;opacity:0;pointer-events:none;transform:scale(.96);transform-origin:top left;transition:opacity .12s,transform .12s}
.ctxm.on{z-index:66;opacity:1;pointer-events:auto;transform:none}
.ctxm div{padding:8px 12px;border-radius:8px;cursor:pointer;display:flex;gap:8px;align-items:center}
.ctxm div:hover{background:#ffffff12}
.ctxm div.dng{color:#ff9aa1}
.pal{display:flex;gap:8px;flex-wrap:wrap;margin-top:6px}
.grip{display:inline-flex;width:14px;flex:none;opacity:0;cursor:grab;color:var(--mut);transition:opacity .15s}
.tag:hover .grip,.sc:hover .grip{opacity:.75}
.tag,.sc{position:relative;transition:margin .18s ease,opacity .15s,border-color .15s,background .15s}
.tag.ins-b,.sc.ins-b{margin-top:16px}
.tag.ins-a,.sc.ins-a{margin-bottom:16px}
.tag.ins-b::before,.sc.ins-b::before{content:"";position:absolute;left:4px;right:4px;top:-11px;height:2px;border-radius:2px;background:var(--acc)}
.tag.ins-a::after,.sc.ins-a::after{content:"";position:absolute;left:4px;right:4px;bottom:-11px;height:2px;border-radius:2px;background:var(--acc)}
.dragging{opacity:.35}
.ghost{opacity:.95;box-shadow:0 14px 34px #000b;background:var(--card);border-radius:12px}
body.sorting,body.sorting *{cursor:grabbing!important}
.ovwrap{display:grid;grid-template-columns:minmax(0,1fr) 300px;gap:16px}
.pg-scroll>.ovwrap{max-width:1000px}
.ovprev{position:sticky;top:0;align-self:start;border-radius:16px;overflow:hidden;min-height:220px;background:repeating-conic-gradient(#2a2d33 0% 25%,#1d2025 0% 50%) 50%/20px 20px;border:1px solid #ffffff14;padding:14px}
.ovin{transform:scale(.8);transform-origin:top left;width:max-content}
.ovrow{display:flex;align-items:center;gap:10px}
.ovk{display:inline-flex;align-items:center;justify-content:center;min-width:30px;padding:3px 9px;border-radius:8px;background:#2B2E35;color:#F2F3F5;font-weight:700}
.ovn{color:#F2F3F5;font-weight:600;text-shadow:0 1px 3px #000a}
input[type=range]{accent-color:var(--acc);width:200px}
.sv{min-width:46px;color:#c6ccd9;font-size:12px}
select.in{padding:8px 10px}
.rules-bar{display:flex;align-items:center;gap:12px;padding:0 32px 8px;color:var(--mut);font-size:12px;flex:none;min-height:30px}
.rules-body{max-width:780px;line-height:1.65;color:#d5dae5}
.rules-body h1,.rules-body h2,.rules-body h3,.rules-body h4{color:#fff;margin:18px 0 8px}
.rules-body a{color:var(--acc);text-decoration:underline;cursor:pointer}
.rules-body li{margin:3px 0}
.rules-body p{margin:8px 0}
.spin{width:14px;height:14px;border-radius:50%;border:2px solid #ffffff30;border-top-color:var(--acc);animation:sp .8s linear infinite;display:inline-block}
@keyframes sp{to{transform:rotate(360deg)}}
.notes-area{width:100%;min-height:320px;resize:vertical;line-height:1.6;max-width:780px}
#p-notes{flex-direction:column}
.notes-head{display:flex;align-items:flex-end;justify-content:space-between;gap:12px}
.notes-actions{display:flex;align-items:center;justify-content:flex-end;gap:6px;flex-wrap:wrap}
.notes-actions .in{height:32px;padding:5px 8px;font-size:12px}
.notes-actions .btn{padding:6px 10px;font-size:12px;display:inline-flex;align-items:center;justify-content:center;min-height:32px;white-space:nowrap}
.notes-actions button.btn{appearance:none;-webkit-appearance:none;border:1px solid #ffffff18;font:inherit;font-size:12px;cursor:pointer}
.notes-actions button.btn.pri{border-color:transparent}
.notes-head{align-items:center;flex-wrap:wrap}
.notes-actions{display:flex;align-items:center;justify-content:flex-end;gap:7px;flex-wrap:wrap;min-width:0}
.nt-color-tool{position:relative;display:inline-flex;align-items:center;justify-content:center;width:42px;height:30px;border-radius:8px;background:#ffffff0a;overflow:hidden}
.nt-color-tool .tb2{width:30px;min-width:30px}
.nt-color-swatch{position:absolute;right:4px;bottom:3px;width:10px;height:10px;border:1px solid #ffffff99;border-radius:50%;cursor:pointer;z-index:2}
.nt-color-picker{position:absolute;right:1px;bottom:1px;width:16px;height:16px;padding:0;opacity:0;cursor:pointer;z-index:3;border-radius:50%}
.nt-load-error{padding:10px;color:#ffb4a9;font-size:12px;line-height:1.45}
.nt-load-error p{color:var(--mut)}
.hidden-file{display:none!important}
.nt-wrap{flex:1;display:flex;min-height:0;padding:0 24px 18px 32px;gap:16px}
.nt-side{width:230px;flex:none;display:flex;flex-direction:column;min-height:0}
.ntitem{display:flex;align-items:center;gap:8px;padding:8px 10px;border-radius:10px;cursor:pointer;color:#c9cfdb;transition:background .15s}
.ntitem:hover{background:#ffffff0d}
.ntitem.on{background:color-mix(in srgb,var(--acc) 18%,transparent);color:#fff}
.ntitem .tn{flex:1;overflow:hidden;text-overflow:ellipsis;white-space:nowrap}
.ntitem .ib{opacity:0;width:22px;height:22px}
.ntitem:hover .ib{opacity:.85}
.nt-main{flex:1;min-width:0;display:flex;flex-direction:column;min-height:0}
.nt-bar{display:flex;flex-wrap:wrap;align-items:center;gap:4px;padding:8px 10px;background:var(--card);border-radius:12px;margin-bottom:10px}
.tb2{appearance:none;-webkit-appearance:none;min-width:30px;height:30px;padding:0 6px;border:1px solid #ffffff18;border-radius:8px;background:#1b1e25;color:#e5e9f2;display:inline-flex;align-items:center;justify-content:center;cursor:pointer;transition:background .15s,border-color .15s;font:inherit;font-size:13px}
.tb2:hover{background:#292e38;border-color:#ffffff35}
.tb2:focus-visible{outline:2px solid var(--acc);outline-offset:1px}
.tb2 .tx{font-weight:700}
.tb2 .tx.i{font-style:italic;font-weight:400;font-family:Georgia,serif}
.tb2 .tx.u{text-decoration:underline}
.tb2 .tx.s{text-decoration:line-through}
.tb-sep{width:1px;height:20px;background:#ffffff20;margin:0 6px}
.nt-bar select.in{padding:4px 8px;font-size:12px}
.nt-bar input[type=color]{width:24px;height:24px}
.nt-scroll{flex:1;overflow:auto;background:#101114;border-radius:14px;padding:22px 18px}
.paper{background:#fff;color:#1c1c1e;max-width:820px;min-height:100%;margin:0 auto;padding:44px 52px;border-radius:4px;box-shadow:0 6px 30px #0008;font:15px/1.65 "Segoe UI",Arial,sans-serif;outline:none;user-select:text;-webkit-user-select:text;overflow-wrap:anywhere;cursor:text}
.paper:empty::before{content:"Начните печатать…";color:#9aa0a6}
.paper h1{font-size:28px;margin:.6em 0 .3em}
.paper h2{font-size:22px;margin:.6em 0 .3em}
.paper h3{font-size:18px;margin:.6em 0 .3em}
.paper p{margin:.4em 0}
.paper a{color:#1a56d6;text-decoration:underline}
.paper ul,.paper ol{margin:.4em 0;padding-left:1.6em}
.paper hr{border:0;border-top:1px solid #ccc;margin:14px 0}
.nt-stat{color:var(--mut);font-size:12px;padding:6px 4px 0}
.anch{display:grid;grid-template-columns:repeat(3,34px);grid-template-rows:repeat(3,24px);gap:6px;padding:10px;border:1px solid #ffffff1c;border-radius:10px;background:#14161b;width:max-content}
.anch i{border-radius:4px;border:1px solid #ffffff30;cursor:pointer;transition:background .15s,border-color .15s}
.anch i:hover{border-color:var(--acc)}
.anch i.on{background:var(--acc);border-color:var(--acc)}
.anch i.blank{border:0;cursor:default}
.presets{display:flex;gap:10px;flex-wrap:wrap}
.pst{width:150px;border-radius:14px;border:2px solid #ffffff14;background:#14161b;cursor:pointer;transition:border-color .15s;overflow:hidden}
.pst:hover{border-color:#ffffff40}
.pst.on{border-color:var(--acc)}
.pst .pv2{height:96px;padding:8px;overflow:hidden;background:repeating-conic-gradient(#2a2d33 0% 25%,#1d2025 0% 50%) 50%/16px 16px}
.pst .pv2 .ovin{transform:scale(.55);transform-origin:top left}
.pst .pn{padding:8px 10px;font-weight:600;font-size:12px}
.ovmock{position:relative;aspect-ratio:16/9;border-radius:12px;overflow:hidden;background:linear-gradient(180deg,#1b2740,#3a2f28);border:1px solid #ffffff1c;margin-bottom:8px}
.ovmock .ovdrag{position:absolute;transform-origin:top left;cursor:grab;outline:1px dashed #ffffff66}
.ovin.lay-row{display:flex;align-items:center;gap:14px}
.ovin.lay-row .ovgrp{display:flex;align-items:center;gap:12px}
.ovin.lay-row .ovbody{display:flex;gap:14px}
.ovin:not(.lay-row) .ovbody{display:flex;flex-direction:column;align-items:stretch}
.ovin.bd-pill:not(.lay-row) .ovbody{align-items:flex-start}
.ovin.bd-panel{padding:12px 14px;border-radius:14px}
.ovrow.pill{border-radius:999px;padding:3px 12px 3px 6px;width:max-content;max-width:100%;box-sizing:border-box}
.ovin.bd-pill .ovk{background:transparent!important}
.ovin.lay-row .ovrow.pill{width:max-content}
.ovk2{font-weight:700}
.ovhd{font-weight:700}
.ovin.lay-compact .ovk{padding:2px 7px}
.g{position:fixed;z-index:100}
.g[data-d=r]{right:0;top:42px;bottom:14px;width:5px;cursor:ew-resize}
.g[data-d=l]{left:0;top:42px;bottom:14px;width:5px;cursor:ew-resize}
.g[data-d=b]{bottom:0;left:14px;right:14px;height:5px;cursor:ns-resize}
.g[data-d=t]{top:0;left:14px;right:60px;height:4px;cursor:ns-resize}
.g[data-d=br]{right:0;bottom:0;width:14px;height:14px;cursor:nwse-resize}
.g[data-d=bl]{left:0;bottom:0;width:14px;height:14px;cursor:nesw-resize}
.g[data-d=tl]{left:0;top:0;width:12px;height:12px;cursor:nwse-resize}
.g[data-d=tr]{right:0;top:0;width:10px;height:10px;cursor:nesw-resize}

.app[data-ui-theme="modern"]{
 --bg:#111823;--bg2:#172231;--card:#1d2a39;--line:#344457;--txt:#edf3fa;--mut:#94a8bd;
}
.app[data-ui-theme="modern"] .tb,.app[data-ui-theme="modern"] .side,.app[data-ui-theme="modern"] .nav,.app[data-ui-theme="modern"] .savebar{box-shadow:0 3px 14px #0002}
.app[data-ui-theme="modern"] .card{border-color:#ffffff12;box-shadow:0 7px 22px #0002;border-radius:17px}
.app[data-ui-theme="modern"] .sc{border-color:#ffffff0a;border-radius:13px}
.app[data-ui-theme="modern"] .in{background:#121d2a;border-color:#3a4b60}
.app[data-ui-theme="modern"] .btn:not(.pri){background:#ffffff12;border:1px solid #ffffff0d}
.app[data-ui-theme="modern"] .ni,.app[data-ui-theme="modern"] .tag{border-radius:11px}
.app[data-ui-theme="compact"]{
 --bg:#131519;--bg2:#101216;--card:#191c22;--line:#292e37;--txt:#e6e9ef;--mut:#8992a2;
}
.app[data-ui-theme="compact"] .card{padding:14px 16px;border-radius:12px;margin-bottom:10px}
.app[data-ui-theme="compact"] .sc{padding:8px 9px;border-radius:9px}
.app[data-ui-theme="compact"] .tag{padding:6px 7px 6px 9px}
.app[data-ui-theme="compact"] .ni{padding:8px 10px;border-radius:9px}
.app[data-ui-theme="compact"] .btn{padding:6px 10px}
.app[data-ui-theme="compact"] .chip{padding:6px 11px}
.app[data-ui-theme="compact"] .srow{margin-top:11px}
.app[data-ui-theme="compact"] .in{padding:6px 8px;border-radius:6px}
.app[data-ui-theme="minimal"]{
 --bg:#15171b;--bg2:#15171b;--card:#1a1c21;--line:#282b32;--txt:#e8eaf0;--mut:#9aa2b0;
}
.app[data-ui-theme="minimal"] .card{border-color:transparent;border-radius:9px;box-shadow:none;background:color-mix(in srgb,var(--card) 72%,transparent)}
.app[data-ui-theme="minimal"] .sc{background:transparent;border-color:var(--line);border-radius:8px}
.app[data-ui-theme="minimal"] .sc.on{background:color-mix(in srgb,var(--acc) 8%,transparent);border-color:color-mix(in srgb,var(--acc) 55%,var(--line))}
.app[data-ui-theme="minimal"] .btn:not(.pri){background:transparent;border:1px solid var(--line)}
.app[data-ui-theme="minimal"] .ni.on{background:color-mix(in srgb,var(--acc) 11%,transparent)}
.app[data-ui-theme="minimal"] .tag.on{box-shadow:inset 2px 0 0 var(--acc)}

.app[data-ui-theme="modern"] .nt-bar{background:#1d2a39;border:1px solid #ffffff10}
.app[data-ui-theme="modern"] .tb2{background:#172231;border-color:#3a4b60;color:#edf3fa}
.app[data-ui-theme="modern"] .nt-scroll{background:#121d2a}
.app[data-ui-theme="modern"] .ctxm,.app[data-ui-theme="modern"] .profbar{background:#1d2a39;border-color:#3a4b60}
.app[data-ui-theme="compact"] .nt-bar{padding:6px 8px;gap:3px;border-radius:9px}
.app[data-ui-theme="compact"] .tb2{height:27px;min-width:27px;border-radius:6px}
.app[data-ui-theme="minimal"] .nt-bar{background:transparent;border:1px solid var(--line);border-radius:8px}
.app[data-ui-theme="minimal"] .tb2{background:transparent;border-color:var(--line);border-radius:5px}
.app[data-ui-theme="minimal"] .nt-scroll{background:#111317;border:1px solid var(--line);border-radius:9px}
.app[data-ui-theme="minimal"] .ctxm,.app[data-ui-theme="minimal"] .profbar{background:#1a1c21;border-color:var(--line);box-shadow:0 10px 24px #0006}
#app[data-nav-mode="sidebar"][data-ui-layout="wide"] .nav{width:210px}
#app[data-nav-mode="sidebar-compact"][data-ui-layout="wide"] .nav{width:72px}
.app[data-ui-layout="wide"] .side{width:220px}
.app[data-ui-layout="wide"] .col2{width:320px}
.app[data-ui-layout="wide"] .col3{padding-left:20px;padding-right:20px}
.app[data-ui-layout="wide"] .pg-head{padding-left:40px;padding-right:40px}
.app[data-ui-layout="wide"] .pg-scroll{padding-left:40px;padding-right:40px}
.app[data-ui-layout="wide"] .nt-side{width:260px}
#app[data-nav-mode="sidebar"][data-ui-layout="compact"] .nav{width:164px;padding:10px 7px;gap:2px}
#app[data-nav-mode="sidebar-compact"][data-ui-layout="compact"] .nav{width:58px;padding:9px 5px;gap:5px}
.app[data-ui-layout="compact"][data-nav-mode="dynamic"] .nav.open,.app[data-ui-layout="compact"][data-nav-mode="topbar"] .nav{gap:6px;padding-top:7px;padding-bottom:7px}
.app[data-ui-layout="compact"] .side{width:172px;padding:9px 7px}
.app[data-ui-layout="compact"] .col2{width:238px;padding:9px 7px}
.app[data-ui-layout="compact"] .col3{padding:9px 10px;gap:7px}
.app[data-ui-layout="compact"] .pg-head{padding:16px 22px 4px}
.app[data-ui-layout="compact"] .pg-head h1{font-size:20px}
.app[data-ui-layout="compact"] .pg-scroll{padding:8px 22px 16px}
.app[data-ui-layout="compact"] .nt-side{width:190px}
.app[data-ui-layout="compact"] .nt-wrap{gap:12px;padding:0 18px 14px 22px}
.ui-nav-grid{display:grid;grid-template-columns:repeat(3,minmax(0,1fr));gap:10px;width:100%}
.ui-nav-card{min-width:0;padding:9px;border:1px solid var(--line);border-radius:12px;background:#ffffff05;cursor:pointer;transition:border-color .15s,background .15s,transform .15s}
.ui-nav-card:hover{border-color:#ffffff48;transform:translateY(-1px)}
.ui-nav-card.on{border-color:var(--acc);background:color-mix(in srgb,var(--acc) 9%,var(--card));box-shadow:0 0 0 1px color-mix(in srgb,var(--acc) 28%,transparent)}
.ui-nav-demo{height:58px;display:flex;align-items:center;gap:7px;padding:7px;border:1px solid #ffffff16;border-radius:8px;background:#141519;overflow:hidden}
.nav-demo-brand{display:block;width:24px;height:7px;border-radius:5px;background:#8b91a2;opacity:.65;flex:none}
.nav-demo-links{display:flex;align-items:center;gap:4px;flex:1;min-width:0}
.nav-demo-links i{display:block;height:18px;flex:1;border-radius:5px;background:#303746;border:1px solid #ffffff0c}
.nav-demo-dynamic{position:relative}.nav-demo-dynamic .nav-demo-links i{height:13px;border-radius:7px}
.nav-demo-topbar .nav-demo-links i{height:26px}
.nav-demo-sidebar,.nav-demo-sidebar-compact{align-items:flex-start}.nav-demo-sidebar .nav-demo-links,.nav-demo-sidebar-compact .nav-demo-links{flex-direction:column;align-items:stretch;gap:3px}.nav-demo-sidebar .nav-demo-links i{height:8px;flex:none}.nav-demo-sidebar-compact .nav-demo-links{flex:0 0 15px;align-items:center}.nav-demo-sidebar-compact .nav-demo-links i{width:11px;height:7px;flex:none;border-radius:3px}
.nav-align-demo{justify-content:flex-start}.nav-align-demo .nav-demo-links{flex:none;gap:3px}.nav-align-demo .nav-demo-links i{width:18px;flex:none;height:19px}.nav-align-center{justify-content:center}.nav-align-right{justify-content:flex-end}
.nav-size-demo .nav-demo-links{gap:4px}.nav-size-demo .nav-demo-links i{flex:none;width:24px;height:22px}.nav-size-compact .nav-demo-links i{width:19px;height:16px;border-radius:4px}.nav-size-standard .nav-demo-links i{width:27px;height:25px;border-radius:6px}
.ui-nav-order{display:flex;flex-direction:column;gap:6px}
.ui-nav-order-row{display:flex;align-items:center;gap:10px;min-height:39px;padding:5px 8px;border:1px solid var(--line);border-radius:9px;background:#ffffff04}
.ui-nav-order-index{width:22px;text-align:center;color:var(--mut);font-size:11px;font-variant-numeric:tabular-nums}
.ui-nav-order-name{flex:1;font-weight:600}
.ui-nav-order-actions{display:flex;align-items:center;gap:4px}
.ui-nav-order-actions .ib{width:27px;height:27px;background:#ffffff08;font-size:16px}
.ui-nav-order-actions .ib.disabled{opacity:.22;pointer-events:none}
.ui-theme-grid,.ui-layout-grid{display:grid;grid-template-columns:repeat(4,minmax(0,1fr));gap:10px;width:100%}
.ui-layout-grid{grid-template-columns:repeat(3,minmax(0,1fr))}
.ui-theme-card,.ui-layout-card{min-width:0;padding:9px;border:1px solid var(--line);border-radius:12px;background:#ffffff05;cursor:pointer;transition:border-color .15s,background .15s,transform .15s}
.ui-theme-card:hover,.ui-layout-card:hover{border-color:#ffffff48;transform:translateY(-1px)}
.ui-theme-card.on,.ui-layout-card.on{border-color:var(--acc);background:color-mix(in srgb,var(--acc) 9%,var(--card));box-shadow:0 0 0 1px color-mix(in srgb,var(--acc) 28%,transparent)}
.ui-theme-demo{height:72px;display:flex;gap:5px;padding:6px;border-radius:8px;background:#141519;overflow:hidden;border:1px solid #ffffff12}
.ui-theme-demo .demo-side{width:25%;border-radius:5px;background:#101114;border:1px solid #ffffff10}
.ui-theme-demo .demo-main{flex:1;display:flex;flex-direction:column;gap:5px;padding:3px}
.ui-theme-demo .demo-main i{display:block;height:13px;border-radius:4px;background:#1c1e24;border:1px solid #ffffff0c}
.demo-modern{background:#111823}.demo-modern .demo-side{background:#172231}.demo-modern .demo-main i{background:#1d2a39;border-radius:6px}
.demo-compact{background:#131519}.demo-compact .demo-side{background:#101216}.demo-compact .demo-main{gap:3px}.demo-compact .demo-main i{height:10px;border-radius:3px}
.demo-minimal{background:#15171b}.demo-minimal .demo-side{background:#15171b;border-color:#282b32}.demo-minimal .demo-main i{background:#1a1c21;border:0;border-radius:2px}
.ui-theme-name,.ui-layout-name{font-weight:650;font-size:12px;margin:8px 1px 2px}
.ui-theme-desc{font-size:11px;line-height:1.35;color:var(--mut);margin:0 1px 2px;min-height:29px}
.ui-layout-preview{height:48px;display:flex;gap:4px;padding:5px;border:1px solid #ffffff18;border-radius:8px;background:#141519}
.ui-layout-preview i{display:block;border-radius:3px;background:#303541}
.ui-layout-preview i:first-child{width:22%}.ui-layout-preview i:nth-child(2){width:30%}.ui-layout-preview i:nth-child(3){flex:1;background:#242a35}
.layout-wide i:first-child{width:25%}.layout-wide i:nth-child(2){width:36%}
.layout-compact i:first-child{width:17%}.layout-compact i:nth-child(2){width:25%}
@media(max-width:900px){.ui-theme-grid{grid-template-columns:repeat(2,minmax(0,1fr))}.ui-layout-grid{grid-template-columns:1fr}.ui-nav-grid{grid-template-columns:1fr}}
@media(max-width:900px){#app[data-nav-mode="sidebar"] .nav{width:64px}}

.app[data-ui-theme="modern"] .nav-trigger,.app[data-ui-theme="modern"] .helpbtn{background:#ffffff0e;border-color:#ffffff18}
.app[data-ui-theme="minimal"] .nav-trigger,.app[data-ui-theme="minimal"] .helpbtn{background:transparent;border-color:var(--line)}
.app[data-ui-theme="compact"] .nav-trigger,.app[data-ui-theme="compact"] .helpbtn{height:28px;border-radius:7px;padding:0 9px}

</style>
</head>
<body>
<div class="app" id="app">
  <div class="tb" id="tb">
    <div class="brand"><span class="logo" data-i="logo" data-s="20"></span>Amazing Binder<small id="ver">RP-биндер</small></div>
    <div class="nav-trigger" id="nav-toggle" role="button" tabindex="0" aria-controls="nav" aria-expanded="false" title="Открыть или закрыть основную навигацию"><span data-i="list" data-s="16"></span><span>Разделы</span><span class="arr"><span data-i="chevron" data-s="14"></span></span></div>
    <div class="profbtn" id="prof-btn" title="Профили"><span data-i="user" data-s="16"></span><span class="pdot" id="prof-dot"></span><span id="prof-name">Основной</span><span data-i="chevron" data-s="14"></span></div>
    <div class="sp"></div>
    <div class="helpbtn" id="b-help" role="button" tabindex="0" title="Открыть обучение"><span data-i="help" data-s="16"></span><span>Обучение</span></div>
    <div class="wb" id="b-min" title="Скрыть оверлей (Insert)"><span data-i="minus" data-s="16"></span></div>
    <div class="wb x" id="b-x" title="Закрыть скрипт"><b><span data-i="x" data-s="16"></span></b></div>
  </div>
  <div class="shell">
    <nav class="nav" id="nav" aria-label="Основные разделы">
      <div class="ni on" id="b-bind" data-p="bind" role="button" tabindex="0"><span data-i="edit"></span><span class="lbl">Отыгровки</span></div>
      <div class="ni" id="b-notes" data-p="notes" role="button" tabindex="0"><span data-i="doc"></span><span class="lbl">Заметки</span></div>
      <div class="ni" id="b-set" data-p="set" role="button" tabindex="0"><span data-i="sliders"></span><span class="lbl">Настройки</span></div>
      <div class="ni" id="b-log" data-p="log" role="button" tabindex="0"><span data-i="book"></span><span class="lbl">Журнал</span></div>
    </nav>
    <div class="pages">
    <div class="main page on" id="p-bind">
    <div class="side">
      <div class="h"><span>Разделы</span><span class="ib add" id="tag-add" title="Новый раздел"><span data-i="plus" data-s="16"></span></span></div>
      <div class="list" id="tags"></div>
      <div class="keys" id="keys"></div>
    </div>
    <div class="col2">
      <div class="h"><span id="tag-title">Отыгровки</span><span class="ib add" id="sc-add" title="Новая отыгровка"><span data-i="plus" data-s="16"></span></span></div>
      <div class="bind-search"><input class="in" id="bind-search" type="search" placeholder="Поиск по названию и тексту…" autocomplete="off"><span class="ib" id="bind-search-clear" title="Очистить поиск"><span data-i="x" data-s="14"></span></span></div>
      <div class="list" id="scripts"></div>
    </div>
    <div class="col3">
      <div class="r1x"><input class="in" id="nm" placeholder="Название отыгровки" maxlength="60"><div class="btn pri" id="b-run" title="Скрыть оверлей и запустить отыгровку в игре"><span data-i="play" data-s="15"></span>Запустить</div></div>
      <div class="bar" id="cmdbar"></div>
      <div class="bar" id="insbar">
        <div class="cmd ctl" id="b-time"><span class="cn"><span data-i="clock" data-s="15"></span>&lt;time&gt;</span><input class="in sm" id="dly" type="number" min="0" step="100"><select class="in sm" id="dly-u" title="Единица времени"><option value="ms">мс</option><option value="s">сек</option><option value="min">мин</option></select><span class="mini" id="b-time-ins">Вставить</span><span class="mini" id="b-time-all">Всем строкам</span></div>
        <div class="cmd" id="b-id"><span class="cn">{id}</span></div>
        <div class="cmd" id="b-var"><span class="cn"><span data-i="braces" data-s="15"></span>Переменная</span></div>
        <div class="cmd" id="b-pause"><span class="cn"><span data-i="pause" data-s="15"></span>&lt;pause&gt;</span></div>
      </div>
      <div class="ed"><pre id="hl"></pre><textarea id="ta" spellcheck="false"></textarea></div>
      <div class="pvbox" id="pvbox">
        <div class="h"><span>Предпросмотр игрового чата</span><span class="tid">Тестовый ID<input class="in sm" id="tid" value="123" maxlength="5"></span></div>
        <div class="chat" id="prev"></div>
        <div class="pvf" id="pvf"></div>
      </div>
    </div>
    </div>
    <div class="page" id="p-set">
      <div class="pg-head"><h1>Настройки</h1><div class="chips" id="set-tabs"></div></div>
      <div class="pg-scroll" id="set-body"></div>
      <div class="savebar">
        <span class="dirty" id="dirty"></span>
        <div class="btn" id="set-cancel"><span data-i="rotate" data-s="16"></span>Отменить изменения</div>
        <div class="btn pri off" id="set-save"><span data-i="save" data-s="16"></span>Сохранить настройки</div>
      </div>
    </div>
    <div class="page" id="p-log">
      <div class="pg-head"><h1>Журнал обновлений</h1><div class="sub2" id="log-sub"></div></div>
      <div class="pg-scroll" id="log-body"></div>
      <div class="savebar center" id="log-pager"></div>
    </div>
    <div class="page" id="p-notes">
      <div class="pg-head notes-head">
        <div><h1>Заметки</h1><div class="sub2">Импорт и экспорт TXT, HTML и Markdown</div></div>
        <div class="notes-actions" id="nt-actions"></div>
        <input class="hidden-file" id="nt-import-file" type="file" accept=".txt,.html,.htm,.md,.markdown,text/plain,text/html,text/markdown">
      </div>
      <div class="nt-wrap">
        <div class="nt-side">
          <div class="h"><span>Документы</span><span class="ib add" id="nt-add" title="Новая заметка"><span data-i="plus" data-s="16"></span></span></div>
          <div class="list" id="nt-list"></div>
        </div>
        <div class="nt-main">
          <div class="nt-bar" id="nt-bar"></div>
          <div class="nt-scroll"><div class="paper" id="paper" contenteditable="true" spellcheck="false"></div></div>
          <div class="nt-stat" id="nt-stat"></div>
        </div>
      </div>
    </div>
    </div>
  </div>
  <div class="profback" id="profback"></div>
  <div class="profbar" id="profbar"><div class="profgrid" id="profgrid"></div></div>
  <div class="ctxm" id="ctxm"></div>
  <div class="tip" id="tip"></div>
  <div class="toast" id="toast"></div>
  <div class="tut" id="tut" aria-live="polite">
    <div class="tut-top">
      <div class="tabs"><div class="tab on" data-t="0">Обучение</div><div class="tab" data-t="1">Правила RP</div></div>
      <div class="ib" id="tut-x" title="Закрыть обучение"><span data-i="x" data-s="16"></span></div>
    </div>
    <div class="tut-main">
      <div class="tut-figure"><img id="tut-sticker" alt="Стикер помощника" draggable="false"><span class="tut-sticker-shadow"></span><div class="tut-recovery" id="tut-recovery"><div class="msg" id="tut-recovery-msg">Не удалось плавно показать переход.</div><div class="btn pri" id="tut-retry">Повторить и восстановить</div><div class="btn" id="tut-skip-motion">Продолжить без анимации</div><div class="btn" id="tut-open-diagnostics">Открыть журнал ошибок</div></div></div>
      <div class="tut-content"><div class="tutb" id="tutbody"></div></div>
    </div>
  </div>
  <svg class="tut-veil" id="tut-veil" aria-hidden="true" viewBox="0 0 100 100" preserveAspectRatio="none"><path id="tut-veil-path" fill="#08090dcc" fill-rule="evenodd" d=""></path></svg>
  <svg class="tut-liquid" id="tut-liquid" aria-hidden="true" viewBox="0 0 1280 800" preserveAspectRatio="none">
    <defs><filter id="tut-liquid-goo" x="-20%" y="-20%" width="140%" height="140%"><feGaussianBlur in="SourceGraphic" stdDeviation="7.2" result="blur"/><feColorMatrix in="blur" mode="matrix" values="1 0 0 0 0 0 1 0 0 0 0 0 1 0 0 0 0 0 17 -7.2" result="goo"/></filter></defs>
    <path id="tut-liquid-body" d="" fill="#161C21"></path>
    <g id="tut-liquid-particles"></g>
  </svg>
  <div id="tut-loader" aria-hidden="true"><span class="spin"></span><span id="tut-loader-label">Подготовка обучения…</span></div>
  <div id="tut-final-shield" aria-hidden="true"></div>
  <div class="tut-cursor" id="tut-cursor" aria-hidden="true"><svg viewBox="0 0 42 52"><path d="M5 3.8 34.8 27.1c1.7 1.3.8 4-1.3 4.1l-9.6.5 5.2 11.1c.7 1.5 0 3.1-1.5 3.8l-2.7 1.2c-1.5.7-3.1 0-3.8-1.5l-5.2-11.2-6.1 7.3c-1.4 1.7-4.1.8-4.2-1.4L3.8 6c-.1-1.9-.3-3.7 1.2-2.2Z" fill="#f5f2ff" stroke="#171923" stroke-width="2.4" stroke-linejoin="round"/><path d="m8 10 18.5 14.4" stroke="#fff" stroke-width="2" stroke-linecap="round" opacity=".8"/></svg><span></span></div>
  <div class="g" data-d="r"></div><div class="g" data-d="l"></div><div class="g" data-d="b"></div><div class="g" data-d="t"></div>
  <div class="g" data-d="br"></div><div class="g" data-d="bl"></div><div class="g" data-d="tl"></div><div class="g" data-d="tr"></div>
</div>
<script>
"use strict";
window.addEventListener("error",e=>{try{window.chrome.webview.postMessage("jserr\t"+e.message+" (строка "+e.lineno+")");if(typeof tutorialDiagnostic==="function")tutorialDiagnostic(new Error(e.message+" @ "+e.filename+":"+e.lineno),"window-error",{line:e.lineno,column:e.colno})}catch(x){}});
window.addEventListener("unhandledrejection",e=>{try{if(typeof tutorialDiagnostic==="function")tutorialDiagnostic(e.reason,"unhandled-rejection")}catch(x){}});
//PURE-BEGIN
const LIM=125,MINMS=3000;
const uid=()=>Date.now().toString(36)+Math.random().toString(36).slice(2,7);
const esc=s=>String(s).replace(/&/g,"&amp;").replace(/</g,"&lt;").replace(/>/g,"&gt;");
const DEF_CMDS=[
 {c:"/me",col:"#D8A7F0",d:"Действие вашего персонажа. Текст с маленькой буквы, в конце точка.",e:"/me достал служебное удостоверение и показал его."},
 {c:"/do",col:"#7FC4FF",d:"Описание обстановки и фактов. Текст с большой буквы, в конце точка (можно ? или !).",e:"/do Удостоверение в раскрытом виде."},
 {c:"/try",col:"#FFD36B",d:"Попытка действия: исход определяет сервер. Действие с маленькой буквы.",e:"/try открыл дверь автомобиля."},
 {c:"/todo",col:"#F2A7D2",d:"Реплика с действием в формате Фраза*действие. После звёздочки — маленькая буква.",e:"/todo Предъявите документы!*сказал он, протянув руку"},
 {c:"/s",col:"#FF8F8F",d:"Крик: слышно в большем радиусе. Обычная фраза с большой буквы.",e:"/s Всем стоять на месте!"},
 {c:"/b",col:"#B7BFCC",d:"Нон-РП чат (OOC) рядом с вами. Используйте редко и по делу.",e:"/b минуту, отойду"}
];
function defaults(){
 const sc=(n,x)=>({id:uid(),name:n,key:"",text:x});
 const tg=(n,s)=>({id:uid(),name:n,scripts:s||[]});
 const tags=[
  tg("Общее",[sc("Приветствие","/me поправил форму и кивнул.\n<time 3000мс>\n/do Форма опрятная, на груди бейдж.\n<time 3000мс>\n/todo Здравствуйте!*сказал он, улыбнувшись")]),
  tg("Документы",[sc("Показать удостоверение","/me достал удостоверение из кармана.\n<time 3000мс>\n/do Удостоверение в раскрытом виде.\n<pause>\n/me передал удостоверение человеку напротив ({id}).")]),
  tg("Патруль"),tg("ЕСС")];
 return {v:1,tags,cmds:DEF_CMDS.map(c=>({...c,b:1})),textColor:"#FFFFFF",vars:{},
  cfg:{strict:true,defDelay:3000,chatKey:"F6",openWait:180,gameExe:"",seen:false,delayInput:3000,keyToggle:"Insert",keyResume:"F2",keyStop:"F12",sound:true,soundFile:"",verSeen:"",tutorialStep:0,tutorialReducedMotion:false,accent:"#B8A4FF",uiTheme:"classic",uiLayout:"standard",navMode:"dynamic",navOrder:["bind","notes","set","log"],navAlign:"left",navSize:"compact",navCollapsed:false,confirmVars:true,keySecPrev:"PgUp",keySecNext:"PgDn",delayUnit:"ms",defDelayUnit:"ms",ov:{enabled:false,always:false,fsKey:12,fsName:13,font:"Segoe UI",gap:6,opacity:90,showAll:true,onlyCur:false,sections:[],x:-1,y:-1,anchor:"br",dx:0,dy:0,style:"classic",layout:"column",size:"M",keyStyle:"badge",backdrop:"none",heads:false,secKeys:true,colKey:"#F2F3F5",colName:"#F2F3F5",colBadge:"#2B2E35",colHead:"#B8A4FF",colPanel:"#16181D"}},
  sel:{t:tags[0].id,s:tags[0].scripts[0].id}};
}
let S=defaults();
const ME_MSG="В команде /me текст всегда пишется с маленькой буквы и заканчивается точкой";
const DO_MSG="В команде /do текст пишется с большой буквы и заканчивается точкой (допустимы также ? и !)";
const TIME_MSG="Нарушение правил AMAZING ONLINE: задержка между строками должна быть не менее 3000 мс (3 сек), иначе возможен Деморган за NonRP!";
const TIME_SOFT="Задержка меньше 3000 мс. По правилам AMAZING ONLINE между строками нужно не менее 3 сек. Строгий режим выключен, но Деморган за NonRP возможен.";
const CUFF_MSG="Внимание: автоматизация /cuff и /deject запрещена правилами сервера (наказание: Warn за сторонний мод). Используйте только для текстовых отыгровок";
const U_MS=u=>{u=(u||"").toLowerCase();return /^(с|сек|s|sec)$/.test(u)?1000:/^(мин|min|м|m)$/.test(u)?60000:1};
const toMs=(n,u)=>Math.round(parseFloat(String(n).replace(",","."))*U_MS(u));
const RE_TAG=/<\s*time\s*(\d+(?:[.,]\d+)?)\s*(мс|ms|мин|min|сек|sec|с|s|м|m)?\s*>|<\s*pause\s*>|\{[\p{L}\p{N}_]{1,24}\}/giu;
const VAR_RE=/\{([\p{L}\p{N}_]{1,24})\}/gu;
function varNames(text){
 const seen=new Set(),out=[];let m;VAR_RE.lastIndex=0;
 while((m=VAR_RE.exec(String(text)))){const n=m[1],k=n.toLowerCase();if(k==="id"||seen.has(k))continue;seen.add(k);out.push(n)}
 return out;
}
function substVars(t,tid,vars){
 vars=vars||{};
 return String(t).replace(/\{id\}/gi,tid).replace(/\{([\p{L}\p{N}_]{1,24})\}/gu,(m,n)=>{const k=Object.keys(vars).find(x=>x.toLowerCase()===n.toLowerCase());return k&&vars[k]!==""?vars[k]:m});
}
function analyze(line){
 const toks=[],iss=[];let m;
 RE_TAG.lastIndex=0;
 while((m=RE_TAG.exec(line))){
  const g=m[0],t=g[0]==="{"?(/^\{id\}$/i.test(g)?"id":"var"):/pause/i.test(g)?"pause":"time";
  toks.push({s:m.index,e:m.index+g.length,t});
  if(t==="time"&&toMs(m[1],m[2])<MINMS)iss.push({s:m.index,e:m.index+g.length,l:"t",m:S.cfg.strict?TIME_MSG:TIME_SOFT});
 }
 const unk=/<[^<>]*>/g;let u;
 while((u=unk.exec(line))){const at=u.index;if(!toks.some(k=>k.s===at))iss.push({s:at,e:at+u[0].length,l:"y",m:"Тег записан неверно. Допустимы <time 3000мс> и <pause>"})}
 const core=line.replace(RE_TAG,x=>" ".repeat(x.length));
 const cm=/^(\s*)(\/[A-Za-z0-9_]+)(\s*)([\s\S]*)$/.exec(core);
 if(!cm)return{toks,iss};
 const cmd=cm[2].toLowerCase(),cs=cm[1].length,ce=cs+cm[2].length,bs=ce+cm[3].length,body=cm[4].replace(/\s+$/,"");
 const f=/\S/.exec(body);
 const up=c=>c!==c.toLowerCase(),lo=c=>c!==c.toUpperCase();
 const wl=i=>{const w=/^\S+/.exec(body.slice(i));return w?w[0].length:1};
 if(cmd==="/cuff"||cmd==="/deject")iss.push({s:cs,e:ce,l:"y",m:CUFF_MSG});
 if(!f){if(["/me","/do","/try","/todo"].includes(cmd))iss.push({s:cs,e:ce,l:"y",m:"После "+cmd+" нет текста"});return{toks,iss}}
 const fi=f.index,c0=body[fi],n=body.length;
 if(cmd==="/me"){
  if(up(c0))iss.push({s:bs+fi,e:bs+fi+wl(fi),l:"r",m:ME_MSG});
  if(!/\.$/.test(body))iss.push({s:bs+n-1,e:bs+n,l:"r",m:ME_MSG});
 }else if(cmd==="/do"){
  if(lo(c0))iss.push({s:bs+fi,e:bs+fi+wl(fi),l:"r",m:DO_MSG});
  if(!/[.?!]$/.test(body))iss.push({s:bs+n-1,e:bs+n,l:"r",m:DO_MSG});
 }else if(cmd==="/todo"){
  const si=body.indexOf("*");
  if(si<0)iss.push({s:bs+fi,e:bs+n,l:"r",m:"Формат /todo: Фраза*действие. Не хватает звёздочки «*». Пример: /todo Предъявите документы!*сказал он, протянув руку"});
  else{
   const rest=body.slice(si+1),f2=/\S/.exec(rest);
   if(!f2)iss.push({s:bs+si,e:bs+si+1,l:"r",m:"После «*» нужно описать действие, например: *сказал он, улыбнувшись"});
   else if(up(rest[f2.index])){const k=si+1+f2.index;iss.push({s:bs+k,e:bs+k+wl(k),l:"r",m:"В /todo действие после «*» пишется с маленькой буквы"})}
  }
 }else if(cmd==="/try"){
  if(up(c0))iss.push({s:bs+fi,e:bs+fi+wl(fi),l:"y",m:"В /try действие принято писать с маленькой буквы, например: /try открыл дверь автомобиля."});
 }
 return{toks,iss};
}
function parseSteps(text){
 const raw=[],add=x=>{x=x.trim();if(x)raw.push({t:"send",s:x})};
 const re=/<\s*time\s*(\d+(?:[.,]\d+)?)\s*(мс|ms|мин|min|сек|sec|с|s|м|m)?\s*>|<\s*pause\s*>/gi;
 text.split("\n").forEach(line=>{
  let pos=0,m;re.lastIndex=0;
  while((m=re.exec(line))){add(line.slice(pos,m.index));if(m[1]!==undefined)raw.push({t:"wait",ms:toMs(m[1],m[2])});else raw.push({t:"pause"});pos=m.index+m[0].length}
  add(line.slice(pos));
 });
 const min=S.cfg.strict?MINMS:0,out=[];
 raw.forEach((x,i)=>{
  if(x.t==="wait")x.ms=Math.max(x.ms,min);
  out.push(x);
  const nx=raw[i+1];
  if(x.t==="send"&&nx&&nx.t==="send")out.push({t:"wait",ms:Math.max(S.cfg.defDelay,min),def:true});
 });
 return out;
}
function lineColor(line){
 const m=/^\s*(\/[A-Za-z0-9_]+)/.exec(line);
 if(m){const c=S.cmds.find(x=>x.c===m[1].toLowerCase());if(c)return c.col}
 return S.textColor||"#FFFFFF";
}
function keyName(e){
 const c=e.code;let m;
 if((m=/^Key([A-Z])$/.exec(c)))return m[1].toLowerCase();
 if((m=/^Digit(\d)$/.exec(c)))return m[1];
 if(/^F([1-9]|1\d|2[0-4])$/.test(c))return c;
 if(/^Numpad\d$/.test(c))return c;
 const map={NumpadAdd:"NumpadAdd",NumpadSubtract:"NumpadSub",NumpadMultiply:"NumpadMult",NumpadDivide:"NumpadDiv",NumpadDecimal:"NumpadDot",NumpadEnter:"NumpadEnter",Space:"Space",Tab:"Tab",ArrowUp:"Up",ArrowDown:"Down",ArrowLeft:"Left",ArrowRight:"Right",Home:"Home",End:"End",PageUp:"PgUp",PageDown:"PgDn",Delete:"Delete",Backspace:"Backspace",Insert:"Insert"};
 return map[c]||"";
}
function prettyKey(k){
 if(!k)return"";
 const names={"^":"Ctrl + ","!":"Alt + ","+":"Shift + ","#":"Win + "};
 let mods="",i=0;
 while(i<k.length&&names[k[i]]&&k.length>i+1){mods+=names[k[i]];i++}
 let r=k.slice(i),m;
 if((m=/^Numpad(\d)$/.exec(r)))r="Numpad "+m[1];
 else if(r==="XButton1")r="Мышь: боковая 1";
 else if(r==="XButton2")r="Мышь: боковая 2";
 else if(r==="MButton")r="Мышь: колесо";
 else if(r.length===1)r=r.toUpperCase();
 return mods+r;
}
//PURE-END

const $=(s,r)=>(r||document).querySelector(s),$$=(s,r)=>Array.from((r||document).querySelectorAll(s));
const enc=x=>encodeURIComponent(x==null?"":x);
function h(tag,a,c){
 const e=document.createElement(tag);
 for(const k in(a||{})){const v=a[k];if(v==null||v===false)continue;
  if(k==="class")e.className=v;else if(k==="text")e.textContent=v;
  else if(k.startsWith("on"))e.addEventListener(k.slice(2),v);
  else e.setAttribute(k,v===true?"":v)}
 const children=c==null?[]:(Array.isArray(c)?c:[c]);
 children.forEach(x=>{if(x!=null)e.append(x)});
 return e;
}
function post(t,p){
 if(TUTORIAL_SANDBOX_ACTIVE&&!TUTORIAL_ALLOW_PERSIST&&!["tutorial-sticker","jserr","onboarding-show","tutorial-diagnostic","tutorial-diagnostics-open","tutorial-session-start","tutorial-session-end"].includes(t))return;
 try{window.chrome.webview.postMessage(t+"\t"+(p||""))}catch(e){}
}

const APP_VERSION="1.8.6";
// Журнал обновлений. Новые версии добавляются сверху; история ведётся от 1.0.0.
const PER_PAGE=4,MAX_LOG=25;
const CHANGELOG=[
 {v:"1.8.6",d:"2026-12-18",t:[
  {type:"added",text:"Программа вышла в виде бета-сборки: она ещё не полностью готова, возможны ошибки и недоработки. Перед обновлением рекомендуется сделать резервную копию папки «Документы\\AmazingBinder», а о найденных проблемах можно сообщить через Issues на GitHub."},
  {type:"fixed",text:"Обучение отделено от рабочего интерфейса: пользователь видит только неинтерактивную копию, а реальные кнопки и горячие клавиши заблокированы до полного выхода из учебной сцены."},
  {type:"fixed",text:"Жидкая масса использует точный цвет фона карточки #161C21, полностью заполняет её площадь, сохраняет объём при движении и плавно растворяется перед появлением содержимого."},
  {type:"added",text:"Шаг 13 показывает заметки, оформление и оверлей по очереди с таймерами, превращает карточку в каплю между разделами и автоматически переводит к правилам сервера."},
  {type:"fixed",text:"После обучения или принудительного завершения восстанавливаются рабочий интерфейс и ввод; добавлены повтор анимации, резервные способы отображения и журнал TutorialDiagnostics."}
 ]},
 {v:"1.8.5",d:"2026-12-18",t:[
  {type:"fixed",text:"Обучение теперь показывает неинтерактивную копию интерфейса; настоящие элементы управления скрыты до выхода из обучения."},
  {type:"fixed",text:"Жидкость использует точный цвет фона карточки #161C21, непрерывно заполняет её площадь и сохраняет объём при перелёте."},
  {type:"fixed",text:"Добавлены стартовая и завершающая заставки, восстановление кликов, лог диагностики и безопасный повтор анимации."},
  {type:"added",text:"Шаг 13 стал автоматической экскурсией с каплей в левом нижнем углу и таймерами показа разделов."},
 ]},
 {v:"1.8.4",d:"2026-12-18",t:[
  {type:"fixed",text:"Жидкая анимация полностью переработана: частицы остаются видимой массой, цвет совпадает с фоном карточки, а раскрытие больше не заканчивается взрывом."},
  {type:"fixed",text:"Добавлено вступительное появление из вращающейся звезды и плавное заполнение карточки жидкостью; переходы без перелёта сохраняют её позицию."},
  {type:"fixed",text:"Карточка получила заданные позиции по этапам, а повторное позиционирование при каждом движении курсора отключено."},
  {type:"fixed",text:"Экскурсия по заметкам и настройкам показывает каждый раздел 15 секунд и автоматически переходит к правилам сервера."},
  {type:"fixed",text:"Исправлено завершение обучения: крестик показывает подтверждение с грустным стикером, принудительное завершение сохраняет статус, а затем все кнопки интерфейса снова доступны."},
  {type:"fixed",text:"В учебных диалогах отключена отмена, курсор расположен над обычными окнами, но под контекстным меню."}
 ]},
 {v:"1.8.3",d:"2026-12-18",t:[
  {type:"fixed",text:"Переработан жидкий переход: карточка собирается из множества частиц, переносится сразу в рассчитанное положение новой карточки и раскрывается без возврата к кнопке."},
  {type:"fixed",text:"Демонстрационные клики синхронизированы с DOM: исправлены устаревшие элементы, сценарии навигации и управления профилями."},
  {type:"fixed",text:"Увеличены интервалы показа и движения курсора; уменьшенная анимация больше не ускоряет ожидание появления диалогов."},
  {type:"fixed",text:"Улучшено размещение карточки: она избегает редактора, текста отыгровки и предпросмотра чата; закрытие повторного обучения полностью восстанавливает интерфейс."}
 ]},
 {v:"1.8.2",d:"2026-12-18",t:[
  {type:"added",text:"Начата переработка обучения: сценарии отделены от движка, добавлены демонстрационный курсор, адаптивное размещение карточки, подсветка элементов и жидкий переход между шагами."},
  {type:"fixed",text:"Прогресс обязательного первого обучения больше не засчитывается при простом закрытии; текущий шаг сохраняется для продолжения при следующем запуске."},
  {type:"added",text:"Учебные действия работают на временных данных; сообщения сохранения и изменения профилей/заметок блокируются до выхода из демонстрационного режима."},
  {type:"fixed",text:"Первоначальное обучение теперь отмечается для всей установки, а не для отдельного профиля. Старые отметки seen автоматически переносятся в общий статус."}]},
 {v:"1.8.1",d:"2026-12-18",t:[
  {type:"added",text:"Добавлены выравнивание горизонтальной навигации слева, по центру или справа и отдельное центрирование логотипа в заголовке."},
  {type:"added",text:"Добавлен компактный размер навигационных кнопок: уменьшены высота, ширина и внутренние отступы; стандартный размер можно вернуть в настройках."},
  {type:"added",text:"Добавлен режим компактного бокового меню: вертикальная панель содержит только значки разделов, а их названия доступны во всплывающих подсказках."}]},
 {v:"1.8.0",d:"2026-12-18",t:[
  {type:"added",text:"Добавлена динамическая навигация: компактная кнопка «Разделы» раскрывает верхнюю панель, а кнопки разделов появляются последовательно с плавной анимацией."},
  {type:"added",text:"Кнопка «Обучение» вынесена отдельно в заголовок приложения и остаётся доступной независимо от состояния и расположения основного меню."},
  {type:"added",text:"Добавлены альтернативные режимы навигации: выпадающая панель, постоянная верхняя панель и боковое меню. Порядок разделов можно менять в настройках оформления."},
  {type:"fixed",text:"Сохранение и восстановление нового расположения навигации привязано к профилю; прежние профили автоматически получают безопасные значения по умолчанию."}]},
 {v:"1.7.1",d:"2026-12-18",t:[
  {type:"fixed",text:"Исправлена ошибка запуска AutoHotkey: CSS-комментарии внутри встроенной HTML-разметки преждевременно завершали блочный комментарий AHK; стили оформления и компоновки теперь корректно читаются при запуске."}]},
 {v:"1.7.0",d:"2026-12-18",t:[
  {type:"added",text:"Добавлена система оформления основного интерфейса: стили «Classic», «Modern», «Compact» и «Minimal» с отдельными цветовыми палитрами, формами карточек и контролов."},
  {type:"added",text:"Добавлены варианты компоновки основного интерфейса: стандартная, широкая и компактная. Выбор сохраняется отдельно для каждого профиля."},
  {type:"fixed",text:"Настройки внешнего вида применяются сразу для предварительного просмотра и возвращаются к сохранённым значениям при отмене изменений."}]},
 {v:"1.6.7",d:"2026-12-18",t:[
  {type:"fixed",text:"В режиме «Капсулы» убран отдельный серый фон клавиши: клавиша и название действия отображаются на единой общей тёмной подложке; предпросмотр и реальный оверлей используют одинаковое оформление."}]},
 {v:"1.6.6",d:"2026-12-18",t:[
  {type:"fixed",text:"Переработан режим «Капсулы»: каждая пара «клавиша + название отыгровки» размещается в отдельном окне-подложке с собственным скруглённым контуром; текст больше не перекрывается прямоугольным фоном."}]},
 {v:"1.6.5",d:"2026-12-18",t:[
  {type:"fixed",text:"Исправлен импорт заметок: кнопка открывает системный диалог Windows, выбранные TXT, HTML и Markdown-файлы передаются в редактор и добавляются как документы."},
  {type:"fixed",text:"В режиме «Капсулы» каждая отыгровка получает отдельную скруглённую подложку вокруг пары «клавиша + название»; внутренний прямоугольный фон клавиши не перекрывает капсулу."}]},
 {v:"1.6.4",d:"2026-12-18",t:[
  {type:"fixed",text:"Исправлено создание текстовых дочерних элементов интерфейса: ошибка при построении панели заметок больше не прерывает отрисовку списка документов."},
  {type:"fixed",text:"Восстановлена загрузка, отображение, добавление, переименование и удаление документов; существующие записи notes.json сохраняются вместе с дополнительными полями."},
  {type:"added",text:"Возвращены видимые кнопки импорта и экспорта заметок в TXT, HTML и Markdown: текущий документ или все документы."},
  {type:"fixed",text:"Капсулы оверлея теперь имеют индивидуальную ширину по содержимому каждой строки; общий фон окна не объединяет их в одну большую плашку."}]},
 {v:"1.6.3",d:"2026-12-18",t:[
  {type:"fixed",text:"Исправлена логика загрузки списка документов: интерфейс не создаёт пустой список до ответа, повторно читает notes.json и не сохраняет пустые данные до успешной загрузки."},
  {type:"fixed",text:"Восстановлен тёмный стиль кнопок редактора заметок: светлые контурные значки отображаются на тёмной подложке без стандартного светлого фона кнопок."},
  {type:"fixed",text:"Возвращена круглая форма цветовых полей и индикаторов в заметках, настройках и редакторе отыгровок."},
  {type:"fixed",text:"Исправлено скругление реального окна оверлея биндов: его форма применяется при показе и в режиме настройки, а не только в предпросмотре."},
  {type:"fixed",text:"Исправлено отображение типов записей в журнале; история размечена категориями «Добавлено», «Исправлено» и «Удалено» от версии 1.0.0."}]},
 {v:"1.6.2",d:"2026-12-18",t:[
  {type:"fixed",text:"Исправлена загрузка и отображение списка заметок: добавлена совместимость с несколькими прежними форматами notes.json."},
  {type:"added",text:"Добавлена защита от перезаписи заметок при ошибке чтения или повреждённом JSON; исходные данные сохраняются для восстановления."},
  {type:"fixed",text:"Переработано изменение размера выделенного текста: выделение сохраняется после применения размера."},
  {type:"added",text:"Панель заметок получила постоянно видимые кнопки импорта и экспорта, а инструменты цвета — отдельные цветовые индикаторы."},
  {type:"added",text:"Добавлены горячие клавиши редактора: Ctrl+B/I/U/Z/Y/S, Ctrl+Shift+X, Ctrl+Shift+7 и Ctrl+Shift+8."}]},
 {v:"1.6.1",d:"2026-12-18",t:[
  {type:"added",text:"Добавлен глобальный поиск по названиям, тексту и командам отыгровок во всех разделах текущего профиля. Результаты обновляются по мере ввода и показывают исходный раздел."},
  {type:"added",text:"Добавлен импорт заметок из TXT, HTML и Markdown, а также экспорт текущей заметки или всех заметок в TXT, HTML и MD с выбором места сохранения."},
  {type:"added",text:"Резервная копия теперь включает notes.json вместе с настройками активного профиля."},
  {type:"fixed",text:"Исправлено применение размера шрифта в заметках: выбранный размер переводится в точное значение px, а не остаётся максимальным размером браузера."},
  {type:"fixed",text:"Исправлено скругление нативных элементов оверлея и устранено перекрытие фоновых подложек непрозрачными текстовыми контролами."},
  {type:"fixed",text:"Уточнено предупреждение о конфликте клавиш: теперь оно указывает не только занятую отыгровку, но и её раздел. Существующая проверка конфликтов сохранена."},
  {type:"removed",text:"Удалений нет: существующие разделы, настройки, профили и функции сохранены."}]},
 {v:"1.6.0",d:"2026-12-04",t:[
  {type:"removed",text:"Страница «Правила» убрана: вместо неё раздел «Заметки» с редактором как в Word (шрифты, размер, заголовки, цвет, списки, выравнивание, ссылки) и несколькими документами."},
  {type:"added",text:"Время можно писать в секундах и минутах: <time 5с>, <time 1.5мин>. У кнопки задержки и у интервала по умолчанию есть выбор единицы: мс, сек или мин."},
  {type:"added",text:"Оверлей биндов: выбор точки экрана из восьми (плюс свободное положение и точный сдвиг мышью в схеме экрана), стили «Классика», «Минимал», «Плашка», «Капсулы» и «Свой», раскладки, размеры S–XL, цвета."},
  {type:"added",text:"Названия разделов в оверлее с отступом у бинд-ов, режим «Только текущий раздел» и переключение разделов клавишами (по умолчанию PgUp и PgDn, их можно сменить в настройках)."},
  {type:"fixed",text:"Исправлен чёрный фон за буквами оверлея после смены положения."}]},
 {v:"1.5.1",d:"2026-12-03",t:[
  {type:"fixed",text:"Исправлено падение скрипта при запуске отыгровки с {id} или переменными ({звание} и др.): ошибка «Invalid base» в окне значений."},
  {type:"fixed",text:"Исправлена страница «Правила и заметки»: вкладки, заметки и строка состояния теперь идут друг под другом, а не рядом."}]},
 {v:"1.5.0",d:"2026-12-02",t:[
  {type:"added",text:"Профили: у каждого профиля свои разделы, отыгровки, переменные, клавиши, звук и оверлей биндов. Переключатель в шапке, а прежние настройки стали профилем «Основной» (оригинал сохранён как settings.json.bak)."},
  {type:"added",text:"Оверлей биндов поверх игры: прозрачный, клики проходят сквозь него. Настраиваются шрифты, отступы, прозрачность, показ по разделам и положение (режим «Настроить положение»), справа живой предпросмотр."},
  {type:"added",text:"Разделы и отыгровки сортируются перетаскиванием: между элементами появляется линия-индикатор."},
  {type:"added",text:"Страница «Правила»: загрузка правил по ссылкам из настроек, кэш 24 часа, кнопка «Обновить сейчас», вкладки серверов и «Мои заметки»."},
  {type:"fixed",text:"Звук нажатий теперь играет внутри самого окна, поэтому слышен при открытом интерфейсе. В binder-error.log пишется диагностика звука."}]},
 {v:"1.4.1",d:"2026-11-28",t:[
  {type:"fixed",text:"Окно значений переменных стало компактнее: поля идут друг под другом, а строки чата показаны один раз внизу, а не под каждой переменной."},
  {type:"fixed",text:"Окно открывается по центру экрана и помещается целиком, кнопки «Запустить отыгровку» и «Отмена» больше не уходят за его границу."}]},
 {v:"1.4.0",d:"2026-11-27",t:[
  {type:"fixed",text:"Смена клавиши в настройках: поле показывает «Выберите кнопку», Esc отменяет выбор."},
  {type:"added",text:"Переменные с текстом, например {звание}: при первом запуске скрипт спросит значение и покажет строки, куда оно подставится (зелёным). При следующих запусках спросит, оставить значение или изменить."},
  {type:"added",text:"Раздел «Переменные» в настройках: сохранённые значения, добавление и удаление, переключатель «Переспрашивать при каждом запуске»."},
  {type:"added",text:"Кнопка «Переменная» в редакторе, кнопка «Дублировать» у отыгровки и резервная копия настроек в разделе «Данные»."}]},
 {v:"1.3.0",d:"2026-11-27",t:[
  {type:"added",text:"Новый вид интерфейса по мотивам Filee: боковое меню со значками из линий (Отыгровки, Настройки, Журнал, Обучение), карточки со скруглёнными углами, переключатели «Вкл./Выкл.»."},
  {type:"added",text:"Настройки теперь отдельная страница с разделами «Клавиши», «Звук», «Чат», «Игра», «Оформление» и «Данные», кнопками «Сохранить настройки» и «Отменить изменения»."},
  {type:"added",text:"Журнал обновлений открывается отдельной страницей с переключением страниц."},
  {type:"added",text:"Можно выбрать акцентный цвет интерфейса. Кнопки и значки в интерфейсе нарисованы линиями."}]},
 {v:"1.2.1",d:"2026-11-27",t:[
  {type:"fixed",text:"Предупреждения и подсказки (например, о неподходящей клавише) теперь показываются поверх окна настроек, а не прячутся под ним."},
  {type:"fixed",text:"Кнопка проверки звука в настройках больше не воспроизводит звук дважды."}]},
 {v:"1.2.0",d:"2026-11-27",t:[
  {type:"added",text:"В настройках можно назначить клавиши показа окна, продолжения после паузы и остановки отыгровки."},
  {type:"added",text:"Звук нажатий кнопок интерфейса: его можно выключить или выбрать свой WAV-файл."},
  {type:"added",text:"Настройки хранятся в Документах (Документы\\AmazingBinder). Файл settings.json из папки скрипта переносится туда автоматически."},
  {type:"added",text:"Добавлен журнал обновлений: версии скрипта, по 4 записи на странице, не более 25 записей."}]},
 {v:"1.1.0",d:"2026-11-27",t:[
  {type:"fixed",text:"Исправлен пустой интерфейс: окно больше не делается «поверх всех окон», режим отрисовки WebView2 подбирается автоматически."},
  {type:"added",text:"Ctrl+Shift+F10 запускает подбор режима отрисовки заново."}]},
 {v:"1.0.2",d:"2026-11-26",t:[
  {type:"added",text:"Запуск WebView2: несколько попыток с разными параметрами, автоматическая загрузка WebView2Loader.dll, журнал ошибок binder-error.log."}]},
 {v:"1.0.1",d:"2026-11-26",t:[
  {type:"fixed",text:"Исправлена ошибка запуска «Illegal character in expression» из-за вложенных блочных комментариев."}]},
 {v:"1.0.0",d:"2026-11-26",t:[
  {type:"added",text:"Первая версия: разделы и отыгровки, привязка клавиш, мини-HUD, редактор с проверкой правил RP, предпросмотр чата, обучение, отправка в чат через буфер обмена."}]}
];
const KFIELD={toggle:"keyToggle",resume:"keyResume",stop:"keyStop",secPrev:"keySecPrev",secNext:"keySecNext"},KDEF={toggle:"Insert",resume:"F2",stop:"F12",secPrev:"PgUp",secNext:"PgDn"};
const kn=n=>prettyKey(S.cfg[KFIELD[n]]||KDEF[n]);
const fillK=s=>String(s).replace(/@(toggle|resume|stop)@/g,(m,n)=>kn(n));

// ---------- значки из линий ----------
const ICONS={
 edit:'<path d="M12 3H5a2 2 0 0 0-2 2v14a2 2 0 0 0 2 2h14a2 2 0 0 0 2-2v-7"/><path d="M18.375 2.625a1 1 0 0 1 3 3l-9.013 9.014a2 2 0 0 1-.853.505l-2.873.84a.5.5 0 0 1-.62-.62l.84-2.873a2 2 0 0 1 .506-.852z"/>',
 sliders:'<path d="M21 4h-7M10 4H3M21 12h-9M8 12H3M21 20h-5M12 20H3M14 2v4M8 10v4M16 18v4"/>',
 book:'<path d="M2 3h6a4 4 0 0 1 4 4v14a3 3 0 0 0-3-3H2z"/><path d="M22 3h-6a4 4 0 0 0-4 4v14a3 3 0 0 1 3-3h7z"/>',
 help:'<circle cx="12" cy="12" r="10"/><path d="M9.09 9a3 3 0 0 1 5.83 1c0 2-3 3-3 3"/><path d="M12 17h.01"/>',
 keyboard:'<rect x="2" y="4" width="20" height="16" rx="2"/><path d="M6 8h.01M10 8h.01M14 8h.01M18 8h.01M8 12h.01M12 12h.01M16 12h.01M7 16h10"/>',
 volume:'<path d="M11 5 6 9H2v6h4l5 4z"/><path d="M15.54 8.46a5 5 0 0 1 0 7.07"/><path d="M19.07 4.93a10 10 0 0 1 0 14.14"/>',
 chat:'<path d="M21 15a2 2 0 0 1-2 2H7l-4 4V5a2 2 0 0 1 2-2h14a2 2 0 0 1 2 2z"/>',
 gamepad:'<path d="M6 12h4M8 10v4M15 13h.01M18 11h.01"/><rect x="2" y="6" width="20" height="12" rx="2"/>',
 folder:'<path d="M20 20a2 2 0 0 0 2-2V8a2 2 0 0 0-2-2h-7.9a2 2 0 0 1-1.69-.9L9.6 3.9A2 2 0 0 0 7.93 3H4a2 2 0 0 0-2 2v13a2 2 0 0 0 2 2z"/>',
 save:'<path d="M15.2 3a2 2 0 0 1 1.4.6l3.8 3.8a2 2 0 0 1 .6 1.4V19a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2V5a2 2 0 0 1 2-2z"/><path d="M17 21v-7a1 1 0 0 0-1-1H8a1 1 0 0 0-1 1v7M7 3v4a1 1 0 0 0 1 1h7"/>',
 rotate:'<path d="M3 12a9 9 0 1 0 9-9 9.75 9.75 0 0 0-6.74 2.74L3 8"/><path d="M3 3v5h5"/>',
 plus:'<path d="M5 12h14M12 5v14"/>',
 x:'<path d="M18 6 6 18M6 6l12 12"/>',
 minus:'<path d="M5 12h14"/>',
 play:'<path d="M6 3 20 12 6 21z"/>',
 pause:'<rect x="14" y="4" width="4" height="16" rx="1"/><rect x="6" y="4" width="4" height="16" rx="1"/>',
 trash:'<path d="M3 6h18M19 6v14a2 2 0 0 1-2 2H7a2 2 0 0 1-2-2V6M8 6V4a2 2 0 0 1 2-2h4a2 2 0 0 1 2 2v2"/>',
 pencil:'<path d="M17 3a2.85 2.83 0 1 1 4 4L7.5 20.5 2 22l1.5-5.5z"/>',
 clock:'<circle cx="12" cy="12" r="10"/><path d="M12 6v6l4 2"/>',
 palette:'<circle cx="13.5" cy="6.5" r=".5"/><circle cx="17.5" cy="10.5" r=".5"/><circle cx="8.5" cy="7.5" r=".5"/><circle cx="6.5" cy="12.5" r=".5"/><path d="M12 2C6.5 2 2 6.5 2 12s4.5 10 10 10c.926 0 1.648-.746 1.648-1.688 0-.437-.18-.835-.437-1.125-.29-.289-.438-.652-.438-1.125a1.64 1.64 0 0 1 1.668-1.668h1.996c3.051 0 5.555-2.503 5.555-5.554C21.965 6.012 17.461 2 12 2z"/>',
 panel:'<rect x="3" y="3" width="18" height="18" rx="2"/><path d="M9 3v18"/>',
 logo:'<path d="M21 15a2 2 0 0 1-2 2H7l-4 4V5a2 2 0 0 1 2-2h14a2 2 0 0 1 2 2z"/><path d="M8 9h8M8 13h5"/>',
 braces:'<path d="M8 3H7a2 2 0 0 0-2 2v5a2 2 0 0 1-2 2 2 2 0 0 1 2 2v5c0 1.1.9 2 2 2h1M16 21h1a2 2 0 0 0 2-2v-5c0-1.1.9-2 2-2a2 2 0 0 1-2-2V5a2 2 0 0 0-2-2h-1"/>',
 copy:'<rect x="8" y="8" width="14" height="14" rx="2"/><path d="M4 16c-1.1 0-2-.9-2-2V4c0-1.1.9-2 2-2h10c1.1 0 2 .9 2 2"/>',
 user:'<path d="M19 21v-2a4 4 0 0 0-4-4H9a4 4 0 0 0-4 4v2"/><circle cx="12" cy="7" r="4"/>',
 star:'<path d="M11.525 2.295a.53.53 0 0 1 .95 0l2.31 4.679a2.123 2.123 0 0 0 1.595 1.16l5.166.756a.53.53 0 0 1 .294.904l-3.736 3.638a2.123 2.123 0 0 0-.611 1.878l.882 5.14a.53.53 0 0 1-.771.56l-4.618-2.428a2.122 2.122 0 0 0-1.973 0L6.396 21.01a.53.53 0 0 1-.77-.56l.881-5.139a2.122 2.122 0 0 0-.611-1.879L2.16 9.795a.53.53 0 0 1 .294-.906l5.165-.755a2.122 2.122 0 0 0 1.597-1.16z"/>',
 grip:'<circle cx="9" cy="5" r="1"/><circle cx="9" cy="12" r="1"/><circle cx="9" cy="19" r="1"/><circle cx="15" cy="5" r="1"/><circle cx="15" cy="12" r="1"/><circle cx="15" cy="19" r="1"/>',
 shield:'<path d="M20 13c0 5-3.5 7.5-7.66 8.95a1 1 0 0 1-.67-.01C7.5 20.5 4 18 4 13V6a1 1 0 0 1 1-1c2 0 4.5-1.2 6.24-2.72a1.17 1.17 0 0 1 1.52 0C14.51 3.81 17 5 19 5a1 1 0 0 1 1 1z"/>',
 chevron:'<path d="m6 9 6 6 6-6"/>',
 list:'<path d="M8 6h13M8 12h13M8 18h13M3 6h.01M3 12h.01M3 18h.01"/>',
 doc:'<path d="M15 2H6a2 2 0 0 0-2 2v16a2 2 0 0 0 2 2h12a2 2 0 0 0 2-2V7z"/><path d="M14 2v4a2 2 0 0 0 2 2h4M10 9H8M16 13H8M16 17H8"/>',
 redo:'<path d="M21 7v6h-6"/><path d="M3 17a9 9 0 0 1 9-9 9 9 0 0 1 6 2.3l3 2.7"/>',
 alignl:'<path d="M21 6H3M15 12H3M17 18H3"/>',
 alignc:'<path d="M21 6H3M17 12H7M19 18H5"/>',
 alignr:'<path d="M21 6H3M21 12H9M21 18H7"/>',
 alignj:'<path d="M21 6H3M21 12H3M21 18H3"/>',
 listol:'<path d="M10 6h11M10 12h11M10 18h11M4 6h1v4M4 10h2M6 18H4c0-1 2-2 2-3s-1-1.5-2-1"/>',
 indent:'<path d="M21 12H11M21 6H11M21 18H11M3 8l4 4-4 4"/>',
 outdent:'<path d="M21 12H11M21 6H11M21 18H11M7 8l-4 4 4 4"/>',
 link:'<path d="M10 13a5 5 0 0 0 7.54.54l3-3a5 5 0 0 0-7.07-7.07l-1.72 1.71M14 11a5 5 0 0 0-7.54-.54l-3 3a5 5 0 0 0 7.07 7.07l1.71-1.71"/>',
 eraser:'<path d="M20 20H9l-5.5-5.5a2 2 0 0 1 0-2.8l9.2-9.2a2 2 0 0 1 2.8 0l5.2 5.2a2 2 0 0 1 0 2.8L12 20"/>'
};
function svg(n,sz){sz=sz||18;return'<svg viewBox="0 0 24 24" width="'+sz+'" height="'+sz+'" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round">'+(ICONS[n]||"")+"</svg>"}
function ic(n,sz){const e=document.createElement("span");e.className="ico";e.innerHTML=svg(n,sz);return e}

// ---------- состояние и автосохранение ----------
let saveT=0;
function touch(){clearTimeout(saveT);saveT=setTimeout(()=>{post("save",JSON.stringify(S));pushSync()},350)}
function ovKeyLabel(k){
 const N={"^":"Ctrl+","!":"Alt+","+":"Shift+","#":"Win+"};
 let m="",i=0;
 while(i<k.length-1&&N[k[i]]){m+=N[k[i]];i++}
 let r=k.slice(i).replace(/^Numpad/,"Num").replace("XButton1","M4").replace("XButton2","M5").replace("MButton","M3");
 if(r.length===1)r=r.toUpperCase();
 return m+r;
}
function pushSync(){
 const c=S.cfg,o=c.ov||{};
 const l=[["cfg",enc(c.chatKey),c.strict?1:0,c.defDelay,c.openWait,enc(c.gameExe),enc(c.keyToggle),enc(c.keyResume),enc(c.keyStop),c.sound!==false?1:0,enc(c.soundFile),c.confirmVars!==false?1:0,enc(c.keySecPrev||"PgUp"),enc(c.keySecNext||"PgDn")].join("&")];
 S.vars=S.vars||{};
 Object.keys(S.vars).forEach(k=>l.push(["@var",enc(k),enc(S.vars[k])].join("&")));
 l.push("@ov&"+["enabled="+(o.enabled?1:0),"always="+(o.always?1:0),"fsKey="+o.fsKey,"fsName="+o.fsName,"font="+enc(o.font),"gap="+o.gap,"opacity="+o.opacity,"showAll="+(o.showAll?1:0),"onlyCur="+(o.onlyCur?1:0),"cur="+enc(S.sel.t),"sections="+enc((o.sections||[]).join(",")),"x="+o.x,"y="+o.y,
  "anchor="+enc(o.anchor),"dx="+(o.dx||0),"dy="+(o.dy||0),"layout="+enc(o.layout),"size="+enc(o.size),"keyStyle="+enc(o.keyStyle),"backdrop="+enc(o.backdrop),"heads="+(o.heads?1:0),"secKeys="+(o.secKeys!==false?1:0),
  "colKey="+enc(o.colKey),"colName="+enc(o.colName),"colBadge="+enc(o.colBadge),"colHead="+enc(o.colHead),"colPanel="+enc(o.colPanel)].join("&"));
 S.tags.forEach(t=>t.scripts.forEach(sc=>{if(sc.key)l.push([enc(sc.id),enc(sc.key),enc(sc.name),enc(sc.text),enc(t.id),enc(ovKeyLabel(sc.key)),enc(t.name)].join("&"))}));
 post("sync",l.join("\n"));
}
const curTag=()=>S.tags.find(t=>t.id===S.sel.t)||S.tags[0];
const curScript=()=>{const t=curTag();return t.scripts.find(s=>s.id===S.sel.s)||null};
function ensureSel(){const t=curTag();S.sel.t=t.id;if(!t.scripts.find(s=>s.id===S.sel.s))S.sel.s=t.scripts.length?t.scripts[0].id:""}
function load(p,skipIntro){
 let o=null;try{o=JSON.parse(p)}catch(e){}
 const d=defaults();
 if(o&&o.v&&Array.isArray(o.tags)){
  S={...d,...o,cfg:{...d.cfg,...(o.cfg||{})},sel:o.sel||d.sel};
  if(!Array.isArray(S.cmds))S.cmds=d.cmds;
  const have=new Set(S.cmds.map(c=>c.c.toLowerCase()));
  DEF_CMDS.forEach(c=>{if(!have.has(c.c))S.cmds.push({...c,b:1})});
 }else{
  S=d;
  if(skipIntro){const t={id:uid(),name:"Общее",scripts:[]};S.tags=[t];S.sel={t:t.id,s:""}}
 }
 const ovOld=S.cfg.ov||{};
 S.cfg.ov={...d.cfg.ov,...ovOld};
 if(!NAV_MODES.some(x=>x.id===S.cfg.navMode))S.cfg.navMode="dynamic";
 if(!["left","center","right"].includes(S.cfg.navAlign))S.cfg.navAlign="left";
 if(!["compact","standard"].includes(S.cfg.navSize))S.cfg.navSize="compact";
 S.cfg.navOrder=normalizeNavOrder(S.cfg.navOrder);
 if(ovOld.anchor===undefined&&ovOld.x>=0&&ovOld.y>=0)S.cfg.ov.anchor="custom";
 delete S.cfg.rules;
 if(!Array.isArray(S.cfg.ov.sections))S.cfg.ov.sections=[];
 if(!S.tags.length)S.tags.push({id:uid(),name:"Общее",scripts:[]});
 if(!S.vars||typeof S.vars!=="object")S.vars={};
 if(skipIntro){S.cfg.seen=GLOBAL_ONBOARDING_COMPLETED;S.cfg.verSeen=APP_VERSION;S.cfg.tutorialStep=0}
 else if(GLOBAL_ONBOARDING_COMPLETED&&!S.cfg.seen){S.cfg.seen=true;S.cfg.tutorialStep=0}
 ensureSel();applyAccent(S.cfg.accent);applyUiStyle(S.cfg.uiTheme,S.cfg.uiLayout);applyNav(S.cfg.navMode,S.cfg.navOrder,false);renderAll();renderKeys();renderProfBtn();touch();
 $("#app").classList.remove("out");
 if(S.cfg.soundFile)ensureWav(S.cfg.soundFile);
 if(skipIntro)return;
 if(!GLOBAL_ONBOARDING_COMPLETED){S.cfg.verSeen=APP_VERSION;openTutorial(0);post("onboarding-show")}
 else if(S.cfg.verSeen!==APP_VERSION){S.cfg.verSeen=APP_VERSION;touch();setTimeout(()=>go("log"),500)}
}

// ---------- сообщения от AHK ----------
window.chrome.webview.addEventListener("message",e=>{
 const d=String(e.data),i=d.indexOf("\t"),t=i<0?d:d.slice(0,i),p=i<0?"":d.slice(i+1);
 if(t==="onboarding-status")GLOBAL_ONBOARDING_COMPLETED=p==="1";
 else if(t==="init")load(p);
 else if(t==="show"){const ap=$("#app");ap.classList.add("out");requestAnimationFrame(()=>requestAnimationFrame(()=>ap.classList.remove("out")));setTimeout(()=>diag("show"),500);setTimeout(()=>{const x=$("#ta");if(x&&!x.disabled&&!$(".mask.on")&&cur==="bind")x.focus()},80)}
 else if(t==="hide"){$("#app").classList.add("out");hideTip()}
 else if(t==="toast")toast(p);
 else if(t==="tutorial-sticker-data"){
  const q=p.indexOf("\t"),name=q<0?p:p.slice(0,q),b64=q<0?"":p.slice(q+1);
  if(/^\d{2}$/.test(name)&&b64){TUTORIAL_STICKERS[name]="data:image/png;base64,"+b64;if(currentTutorialSticker===name)applyTutorialSticker(name);const exitSticker=$("#tut-exit-sticker");if(name==="12"&&exitSticker)exitSticker.src=TUTORIAL_STICKERS[name]}
 }
 else if(t==="profiles"){try{const o=JSON.parse(p);if(o&&Array.isArray(o.list)&&o.list.length)PROFILES=o}catch(x){}renderProfBtn()}
 else if(t==="profcounts"){PCOUNT={};p.split("\t").forEach(x=>{const k=x.lastIndexOf(":");if(k>0)PCOUNT[x.slice(0,k)]=+x.slice(k+1)});if($("#profbar").classList.contains("open"))renderProfbar()}
 else if(t==="profile-loaded"){
  closeProfbar();DRAFT=null;cur="bind";bindQuery="";$("#bind-search").value="";
  $$(".page").forEach(x=>x.classList.toggle("on",x.id==="p-bind"));
  $$(".nav .ni[data-p]").forEach(x=>x.classList.toggle("on",x.dataset.p==="bind"));
  load(p,true);toast("Профиль: "+curProfile().name);
 }
 else if(t==="notes"){
  notesLoadRequested=false;
  let loaded=false;
  try{
   const parsed=p.trim()?JSON.parse(p):null;
   const known=!parsed||Array.isArray(parsed)||Array.isArray(parsed.list)||["notes","documents","items","data"].some(k=>Array.isArray(parsed[k]))||Object.keys(parsed).length===0||Object.values(parsed).some(v=>typeof v==="string"||(v&&typeof v==="object"&&["html","text","content","body","value"].some(k=>typeof v[k]==="string")));
   if(!known)throw new Error("Неизвестный формат notes.json — исходник сохранён без изменений");
   NOTES=normNotes(parsed);notesReady=true;notesLoadError="";loaded=true;
  }catch(x){notesLoadError="invalid-or-unknown-format";notesReady=false;diag("notes-load-error: "+x.message)}
  // Ошибка отрисовки не должна маскироваться под ошибку чтения JSON и блокировать данные.
  if(cur==="notes")try{renderNotes()}catch(x){diag("notes-render-error: "+x.message);const l=$("#nt-list");if(l)l.textContent="Не удалось отобразить список документов. Данные не перезаписывались."}
 }
 else if(t==="notes-import"){
  const sep=p.indexOf("\t");
  if(sep<0){toast("Не удалось получить содержимое выбранного файла");}
  else{
   try{importNoteContent(p.slice(0,sep),p.slice(sep+1));}
   catch(x){diag("notes-import-error: "+x.message);toast("Не удалось импортировать файл: "+x.message)}
  }
 }
 else if(t==="curtag"){if(S.tags.find(x=>x.id===p)){S.sel.t=p;ensureSel();touch();renderAll()}}
 else if(t==="wavdata")onWavData(p);
 else if(t==="ovpos"){const q=p.split("\t"),a1=+q[1],b1=+q[2],o=S.cfg.ov,c=q[0]==="c";if(c){o.x=a1;o.y=b1}else{o.dx=a1;o.dy=b1}if(DRAFT){if(c){DRAFT.ov.x=a1;DRAFT.ov.y=b1}else{DRAFT.ov.dx=a1;DRAFT.ov.dy=b1}}touch();toast("Положение оверлея биндов сохранено")}
 else if(t==="wavpicked"){if(DRAFT){DRAFT.soundFile=p;const sf=$("#sfile");if(sf)sf.textContent=soundLabel(DRAFT);updDirty()}else{S.cfg.soundFile=p;touch()}pendTest=p;toast("Звук выбран: "+p.split(/[\\/]/).pop())}
 else if(t==="varset"){const i2=p.indexOf("\t"),n=p.slice(0,i2),v=p.slice(i2+1);S.vars=S.vars||{};const k=Object.keys(S.vars).find(x=>x.toLowerCase()===n.toLowerCase())||n;S.vars[k]=v;if(DRAFT)DRAFT.vars[k]=v;touch();toast("Значение {"+n+"} сохранено")}
 else if(t==="gameexe"){if(DRAFT){DRAFT.gameExe=p;const g=$("#gx");if(g)g.value=p;updDirty()}else{S.cfg.gameExe=p;touch()}toast("Окно игры: "+p)}
});

// ---------- подсказки, тосты, диалоги ----------
let toastT=0;
function toast(m){const t=$("#toast");t.textContent=fillK(m);t.classList.add("on");clearTimeout(toastT);toastT=setTimeout(()=>t.classList.remove("on"),3400)}
function showTip(x,y,title,desc,lv,ex){
 const t=$("#tip");t.className="tip on "+(lv||"");t.innerHTML="";
 t.append(h("b",{text:title}),h("div",{text:fillK(desc)}));if(ex)t.append(h("code",{text:fillK(ex)}));
 const w=t.offsetWidth,hh=t.offsetHeight;
 t.style.left=Math.max(8,Math.min(x,innerWidth-w-10))+"px";
 t.style.top=(y+hh>innerHeight-8?Math.max(8,y-hh-34):y)+"px";
}
function hideTip(){$("#tip").classList.remove("on")}
function tipFor(el,title,desc,ex){el.addEventListener("mouseenter",()=>{const r=el.getBoundingClientRect();showTip(r.left,r.bottom+8,title,desc,"",ex)});el.addEventListener("mouseleave",hideTip)}
function dlg(title,body,btns,cls){
 const mask=h("div",{class:"mask"});
 const close=()=>{mask.classList.remove("on");setTimeout(()=>mask.remove(),200)};
 const box=h("div",{class:"dlg"+(cls?" "+cls:"")},[h("h3",{text:title}),body,h("div",{class:"da"},btns.map(b=>h("div",{class:"btn "+(b.c||""),text:b.t,onclick:()=>{if(!b.f||b.f()!==false)close()}})))]);
 mask.append(box);
 mask.addEventListener("mousedown",e=>{if(e.target===mask&&!mask.dataset.tutorialLock)close()});
 document.body.append(mask);requestAnimationFrame(()=>mask.classList.add("on"));
 return close;
}
const row=(l,el)=>h("div",{class:"row"},[h("label",{text:l}),el]);
function askText(title,val,cb){
 const inp=h("input",{class:"in",type:"text",maxlength:"40",style:"width:100%"});inp.value=val||"";
 const ok=()=>{const v=inp.value.trim();if(!v)return false;cb(v)};
 const close=dlg(title,inp,[{t:"Отмена"},{t:"Сохранить",c:"pri",f:ok}]);
 inp.addEventListener("keydown",e=>{if(e.key==="Enter"){if(ok()!==false)close()}else if(e.key==="Escape")close()});
 setTimeout(()=>{inp.focus();inp.select()},60);
}
function askConfirm(msg,okText,cb){dlg("Подтверждение",h("div",{text:msg}),[{t:"Отмена"},{t:okText,c:"dng",f:()=>{cb()}}])}

// ---------- разделы ----------
function renderTags(){
 const box=$("#tags");box.innerHTML="";
 S.tags.forEach((t,i)=>{
  const grip=h("span",{class:"grip","data-nosound":true,title:"Перетащить",onpointerdown:e=>dragSort(e,el,box,"tag",S.tags,()=>{touch();renderAll()})},[ic("grip",14)]);
  const el=h("div",{class:"tag"+(t.id===S.sel.t?" on":""),"data-i":String(i),onclick:()=>{if(Date.now()-justDragged<250)return;S.sel.t=t.id;ensureSel();touch();renderAll()},ondblclick:()=>renameTag(t)},[
   grip,h("span",{class:"tn",text:t.name}),h("span",{class:"n",text:String(t.scripts.length)}),
   h("span",{class:"ib",title:"Переименовать",onclick:e=>{e.stopPropagation();renameTag(t)}},[ic("pencil",14)]),
   h("span",{class:"ib",title:"Удалить раздел",onclick:e=>{e.stopPropagation();delTag(t)}},[ic("trash",14)])]);
  box.append(el);
 });
}
function renameTag(t){askText("Название раздела",t.name,v=>{t.name=v;touch();renderAll()})}
function delTag(t){
 if(S.tags.length<2){toast("Нельзя удалить последний раздел");return}
 askConfirm("Удалить раздел «"+t.name+"» вместе с отыгровками ("+t.scripts.length+")?","Удалить",()=>{S.tags=S.tags.filter(x=>x!==t);ensureSel();touch();renderAll()});
}
function addTag(){askText("Новый раздел","",v=>{const t={id:uid(),name:v,scripts:[]};S.tags.push(t);S.sel.t=t.id;S.sel.s="";touch();renderAll()})}

// ---------- отыгровки и клавиши ----------
let cap=null,bindQuery="";
function renderScripts(){
 const box=$("#scripts"),t=curTag();box.innerHTML="";
 const q=bindQuery.trim().toLocaleLowerCase();
 const entries=q
  ? S.tags.flatMap(tag=>tag.scripts.map(script=>({s:script,tag}))).filter(x=>(String(x.s.name||"")+"\n"+String(x.s.text||"")+"\n"+String(x.tag.name||"")).toLocaleLowerCase().includes(q))
  : t.scripts.map(script=>({s:script,tag:t}));
 $("#tag-title").textContent=q?"Результаты поиска":t.name;
 if(!entries.length){
  box.append(h("div",{class:"empty",text:q?"По запросу «"+bindQuery.trim()+"» ничего не найдено.":"В этом разделе пока нет отыгровок. Нажмите «+», чтобы создать первую."}));
  return;
 }
 entries.forEach(({s,tag},i)=>{
  const first=(s.text||"").split("\n").find(l=>l.trim())||"пусто";
  const kb=h("div",{class:"kb"+(cap===s.id?" cap":s.key?" has":""),title:"Назначить клавишу",onclick:e=>{e.stopPropagation();startCap(s.id)},
   text:cap===s.id?"Выберите кнопку (Esc — отмена)":s.key?prettyKey(s.key):"Назначить клавишу"});
  const grip=q?null:h("span",{class:"grip","data-nosound":true,title:"Перетащить",onpointerdown:e=>dragSort(e,el,box,"sc",tag.scripts,()=>{touch();renderAll()})},[ic("grip",14)]);
  const el=h("div",{class:"sc"+(s.id===S.sel.s&&tag.id===S.sel.t?" on":""),"data-i":String(i),onclick:()=>{if(Date.now()-justDragged<250)return;S.sel.t=tag.id;S.sel.s=s.id;touch();renderAll()}},[
   h("div",{class:"r1"},[grip,h("div",{class:"nm",text:s.name||"Без названия"}),
    h("div",{class:"ib",title:"Запустить",onclick:e=>{e.stopPropagation();runScript(s)}},[ic("play",14)]),
    h("div",{class:"ib",title:"Дублировать",onclick:e=>{e.stopPropagation();S.sel.t=tag.id;S.sel.s=s.id;dupScript(s);}},[ic("copy",14)]),
    h("div",{class:"ib",title:"Удалить",onclick:e=>{e.stopPropagation();S.sel.t=tag.id;S.sel.s=s.id;delScript(s)}},[ic("trash",14)])]),
   q?h("div",{class:"srctag",text:"Раздел: "+tag.name}):null,
   h("div",{class:"pv",text:first}),
   h("div",{class:"r2"},[kb,s.key?h("div",{class:"ib",title:"Убрать клавишу",onclick:e=>{e.stopPropagation();s.key="";touch();renderScripts()}},[ic("x",14)]):null])]);
  box.append(el);
 });
}
function addScript(){const t=curTag(),s={id:uid(),name:"Новая отыгровка",key:"",text:"/me "};t.scripts.push(s);S.sel.s=s.id;touch();renderAll();$("#nm").focus();$("#nm").select()}
function delScript(s){askConfirm("Удалить отыгровку «"+s.name+"»?","Удалить",()=>{const t=curTag();t.scripts=t.scripts.filter(x=>x!==s);ensureSel();touch();renderAll()})}
function runScript(s){if(s)post("run",enc(s.name)+"&"+enc(s.text))}
function startCap(id){cap=id;renderScripts();toast("Нажмите сочетание клавиш или боковую кнопку мыши. Esc — отмена.")}
function finishCap(k){
 const id=cap;cap=null;
 if([S.cfg.keyToggle,S.cfg.keyResume,S.cfg.keyStop,S.cfg.keySecPrev,S.cfg.keySecNext].some(x=>String(x||"").toLowerCase()===String(k).toLowerCase())){toast("Эта клавиша занята служебным действием биндера (показ окна, продолжение паузы или остановка)");renderScripts();return}
 const dup=S.tags.flatMap(t=>t.scripts.map(tag=>({s:tag,t}))).find(x=>String(x.s.key||"").toLowerCase()===String(k).toLowerCase()&&x.s.id!==id);
 if(dup){toast("Клавиша "+prettyKey(k)+" уже назначена на «"+dup.s.name+"» в разделе «"+dup.t.name+"»");renderScripts();return}
 for(const t of S.tags){const s=t.scripts.find(x=>x.id===id);if(s)s.key=k}
 touch();renderScripts();
}
window.addEventListener("keydown",e=>{
 if(TUTORIAL_MIRROR_ACTIVE&&e.isTrusted&&!(e.target&&e.target.closest&&e.target.closest("#tut,#tut-exit-confirm"))){e.preventDefault();e.stopImmediatePropagation();return}
 if(TUTORIAL_SANDBOX_ACTIVE&&e.key==="Escape"&&tutRequired){e.preventDefault();e.stopPropagation();toast("Завершите обучение или закройте программу, чтобы продолжить позже.");return}
 if(!cap)return;
 e.preventDefault();e.stopPropagation();
 if(e.key==="Escape"){cap=null;renderScripts();return}
 if(["Control","Shift","Alt","Meta"].includes(e.key))return;
 const k=keyName(e);
 if(!k){toast("Эта клавиша не поддерживается");return}
 finishCap((e.ctrlKey?"^":"")+(e.altKey?"!":"")+(e.shiftKey?"+":"")+k);
},true);
window.addEventListener("mousedown",e=>{
 if(!cap)return;
 if(e.button===3||e.button===4||e.button===1){e.preventDefault();e.stopPropagation();finishCap(e.button===3?"XButton1":e.button===4?"XButton2":"MButton")}
},true);
window.addEventListener("mouseup",e=>{if(e.button>2)e.preventDefault()},true);
window.addEventListener("auxclick",e=>e.preventDefault(),true);
window.addEventListener("contextmenu",e=>e.preventDefault());
window.addEventListener("wheel",e=>{if(e.ctrlKey)e.preventDefault()},{passive:false});
window.addEventListener("resize",()=>{
 if(TUTORIAL_SANDBOX_ACTIVE&&!tutBusy&&$("#tut").classList.contains("on")&&tutTab===0){const step=TUTORIAL_STEPS[tutI],target=tutorialTarget(step);if(target){updateTutorialSpotlight(target);placeTutorialCard(step,target)}}
});

// ---------- команды и палитра ----------
function renderCmds(){
 const bar=$("#cmdbar");bar.innerHTML="";
 S.cmds.forEach(c=>{
  const col=h("input",{type:"color",title:"Цвет команды "+c.c,oninput:e=>{c.col=e.target.value;touch();renderHL();renderPrev()},onclick:e=>e.stopPropagation()});col.value=c.col;
  const el=h("div",{class:"cmd",onclick:()=>insCmd(c.c)},[col,h("span",{class:"cn",text:c.c}),
   c.b?null:h("span",{class:"cx",title:"Удалить команду",onclick:e=>{e.stopPropagation();S.cmds=S.cmds.filter(x=>x!==c);touch();renderCmds();renderHL();renderPrev()}},[ic("x",12)])]);
  tipFor(el,c.c,c.d,c.e);bar.append(el);
 });
 const tc=h("input",{type:"color",title:"Цвет обычного текста",oninput:e=>{S.textColor=e.target.value;touch();renderHL();renderPrev()}});tc.value=S.textColor;
 const tcw=h("div",{class:"cmd ctl"},[tc,h("span",{class:"cn",text:"Текст"})]);
 tipFor(tcw,"Обычный текст","Цвет строк без команды (локальный чат). По умолчанию белый.");
 const add=h("div",{class:"cmd add",title:"Добавить свою команду",onclick:addCmd},[ic("plus",16)]);
 bar.append(tcw,add);
}
function addCmd(){
 const f={c:h("input",{class:"in",placeholder:"/r",style:"width:120px"}),d:h("input",{class:"in",placeholder:"Короткое описание правила",style:"flex:1"}),e:h("input",{class:"in",placeholder:"/r Принял, выезжаю.",style:"flex:1"}),col:h("input",{type:"color"})};
 f.col.value="#7FC4FF";
 dlg("Своя команда",h("div",{},[row("Команда",f.c),row("Описание",f.d),row("Пример",f.e),row("Цвет",f.col)]),[{t:"Отмена"},{t:"Добавить",c:"pri",f:()=>{
  let c=f.c.value.trim().toLowerCase().replace(/\s+/g,"");if(!c)return false;if(c[0]!=="/")c="/"+c;
  if(S.cmds.some(x=>x.c===c)){toast("Такая команда уже есть");return false}
  S.cmds.push({c,col:f.col.value,d:f.d.value||"Пользовательская команда.",e:f.e.value||(c+" текст"),b:0});
  touch();renderCmds();renderHL();renderPrev();
 }}]);
 setTimeout(()=>f.c.focus(),60);
}

// ---------- редактор ----------
const lineBounds=(v,pos)=>{const s=pos===0?0:v.lastIndexOf("\n",pos-1)+1;let e=v.indexOf("\n",pos);if(e<0)e=v.length;return[s,e]};
function setText(nv,np){const el=$("#ta");el.value=nv;el.focus();el.setSelectionRange(np,np);onEdit()}
function insLine(txt){
 const el=$("#ta");if(!curScript())return;
 const v=el.value,[s,e]=lineBounds(v,el.selectionStart),cur=v.slice(s,e);
 if(cur.trim()==="")setText(v.slice(0,s)+txt+v.slice(e),s+txt.length);
 else setText(v.slice(0,e)+"\n"+txt+v.slice(e),e+1+txt.length);
}
function insCmd(c){
 const el=$("#ta");if(!curScript())return;
 const v=el.value,[s,e]=lineBounds(v,el.selectionStart),cur=v.slice(s,e);
 if(cur.trim()==="")setText(v.slice(0,s)+c+" "+v.slice(e),s+c.length+1);
 else if(!/^\s*[\/<]/.test(cur))setText(v.slice(0,s)+c+" "+v.slice(s),s+c.length+1+(el.selectionStart-s));
 else setText(v.slice(0,e)+"\n"+c+" "+v.slice(e),e+c.length+2);
}
function insVar(n){const el=$("#ta");if(!curScript())return;el.setRangeText("{"+n+"}",el.selectionStart,el.selectionEnd,"end");el.focus();onEdit()}
function knownVars(){
 const set=new Map();
 Object.keys(S.vars||{}).forEach(k=>set.set(k.toLowerCase(),k));
 S.tags.forEach(t=>t.scripts.forEach(sc=>varNames(sc.text).forEach(n=>{if(!set.has(n.toLowerCase()))set.set(n.toLowerCase(),n)})));
 return[...set.values()];
}
function openVarPicker(){
 if(!curScript())return;
 const names=knownVars();
 const inp=h("input",{class:"in",type:"text",maxlength:"24",placeholder:"например: звание",style:"width:100%"});
 const kids=[];
 if(names.length){
  kids.push(h("div",{class:"sub",text:"Уже используемые переменные"}));
  kids.push(h("div",{class:"chips"},names.map(n=>h("div",{class:"chip",onclick:()=>{close();insVar(n)}},[h("span",{text:"{"+n+"}"})]))));
 }
 kids.push(h("div",{class:"sub",style:"margin-top:12px",text:"Новая переменная: буквы, цифры и _, до 24 символов"}));
 kids.push(inp);
 const close=dlg("Вставить переменную",h("div",{},kids),[{t:"Отмена"},{t:"Вставить",c:"pri",f:()=>{
  const n=inp.value.trim();
  if(!n)return false;
  if(!/^[\p{L}\p{N}_]{1,24}$/u.test(n)){toast("Название: буквы, цифры и _ без пробелов, до 24 символов");return false}
  if(n.toLowerCase()==="id"){toast("{id} вставляется отдельной кнопкой");return false}
  insVar(n);
 }}]);
 inp.addEventListener("keydown",e=>{if(e.key==="Enter"){e.preventDefault();const n=inp.value.trim();if(/^[\p{L}\p{N}_]{1,24}$/u.test(n)&&n.toLowerCase()!=="id"){close();insVar(n)}}});
 setTimeout(()=>inp.focus(),60);
}
function dupScript(s){
 const t=curTag(),n={id:uid(),name:(s.name||"Без названия")+" (копия)",key:"",text:s.text};
 t.scripts.splice(t.scripts.indexOf(s)+1,0,n);S.sel.s=n.id;touch();renderAll();toast("Копия создана без назначенной клавиши");
}
function insId(){const el=$("#ta");if(!curScript())return;el.setRangeText("{id}",el.selectionStart,el.selectionEnd,"end");el.focus();onEdit()}
const UF={ms:1,s:1000,min:60000},ULAB={ms:"мс",s:"с",min:"мин"};
function readDelay(){let v=parseFloat(String($("#dly").value).replace(",","."));if(!(v>=0))v=0;S.cfg.delayInput=v;return v}
function delayTag(){return"<time "+readDelay()+ULAB[S.cfg.delayUnit||"ms"]+">"}
function insTime(){insLine(delayTag())}
function setDelayUnit(nu){
 const old=S.cfg.delayUnit||"ms",ms=readDelay()*UF[old];
 S.cfg.delayUnit=nu;
 const v=Math.round(ms/UF[nu]*100)/100;
 $("#dly").value=v;$("#dly").step=nu==="ms"?"100":"0.5";S.cfg.delayInput=v;touch();
}
function applyAll(){
 const sc=curScript();if(!sc)return;
 const tag=delayTag(),isP=l=>/^\s*<\s*pause\s*>\s*$/i.test(l);
 const L=sc.text.split("\n").filter(l=>l.trim()!==""&&!/^\s*<\s*time[^>]*>\s*$/i.test(l));
 const out=[];
 L.forEach((l,i)=>{out.push(l);const n=L[i+1];if(n!==undefined&&!isP(l)&&!isP(n))out.push(tag)});
 $("#ta").value=out.join("\n");onEdit();toast("Между строками выставлено: "+readDelay()+" "+ULAB[S.cfg.delayUnit||"ms"]);
}
function onEdit(){
 const sc=curScript();if(!sc)return;
 sc.text=$("#ta").value;renderHL();renderPrev();renderScripts();touch();
}
let ERRS=[];
function buildLine(line,r,col){
 const n=line.length;
 if(!n)return'<span class="ln">\u200b</span>';
 const tk=new Array(n).fill(""),er=new Array(n).fill(-1);
 r.toks.forEach(t=>{for(let i=t.s;i<t.e;i++)tk[i]=t.t});
 r.iss.forEach(x=>{ERRS.push(x);const id=ERRS.length-1;for(let i=x.s;i<x.e&&i<n;i++)if(er[i]<0)er[i]=id});
 let html="",i=0;
 while(i<n){
  let j=i;while(j<n&&tk[j]===tk[i]&&er[j]===er[i])j++;
  const seg=esc(line.slice(i,j)),cl=[];
  if(tk[i])cl.push("t-"+tk[i]);
  if(er[i]>=0)cl.push("er er-"+ERRS[er[i]].l);
  html+=cl.length?'<span class="'+cl.join(" ")+'"'+(er[i]>=0?' data-e="'+er[i]+'"':"")+">"+seg+"</span>":seg;
  i=j;
 }
 return'<span class="ln" style="color:'+col+'">'+html+"</span>";
}
function renderHL(){
 const sc=curScript(),hl=$("#hl");ERRS=[];
 hl.innerHTML=(sc?sc.text:"").split("\n").map(l=>buildLine(l,analyze(l),lineColor(l))).join("\n");
 hl.scrollTop=$("#ta").scrollTop;
}
function renderEditor(){
 const sc=curScript(),nm=$("#nm"),el=$("#ta");
 nm.disabled=el.disabled=!sc;
 nm.value=sc?sc.name:"";el.value=sc?sc.text:"";
 el.placeholder=sc?"Каждая строка уходит в чат отдельным сообщением":"Создайте отыгровку кнопкой «+» в средней колонке";
 $("#dly").value=S.cfg.delayInput;$("#dly-u").value=S.cfg.delayUnit||"ms";$("#dly").step=(S.cfg.delayUnit||"ms")==="ms"?"100":"0.5";
}

// ---------- предпросмотр чата ----------
function renderPrev(){
 const sc=curScript(),box=$("#prev");box.innerHTML="";
 if(!sc){$("#pvf").textContent="";return}
 const tid=($("#tid").value||"").replace(/\D/g,"")||"123";
 let total=0,lines=0,pauses=0;
 parseSteps(sc.text).forEach(st=>{
  if(st.t==="send"){
   lines++;
   const txt=substVars(st.s,tid,S.vars),d=h("div",{class:"cl"},[h("span",{style:"color:"+lineColor(txt),text:txt.slice(0,LIM)})]);
   if(txt.length>LIM)d.append(h("span",{class:"cut",text:txt.slice(LIM)}),h("span",{class:"wr",text:"⚠ "+txt.length+" из "+LIM+" символов: строка обрежется в игре"}));
   box.append(d);
  }else if(st.t==="wait"){total+=st.ms;box.append(h("div",{class:"gap",text:"⏱ "+(st.ms/1000).toFixed(1)+" сек"+(st.def?" (интервал по умолчанию)":"")}))}
  else{pauses++;box.append(h("div",{class:"gap p",text:"⏸ Пауза: нажмите "+kn("resume")+", чтобы продолжить"}))}
 });
 if(!lines)box.append(h("div",{class:"gap",text:"Здесь появится чат, как он будет выглядеть в игре."}));
 $("#pvf").textContent="Расчётное время: ~"+(total/1000).toFixed(1)+" сек, строк: "+lines+", пауз: "+pauses;
}

// ---------- страницы: навигация, настройки, журнал ----------
const SET_KEYS=["keyToggle","keyResume","keyStop","sound","soundFile","strict","defDelay","chatKey","openWait","gameExe","accent","uiTheme","uiLayout","navMode","navAlign","navSize","tutorialReducedMotion","confirmVars","keySecPrev","keySecNext","defDelayUnit"];
const SET_OBJ=["ov","navOrder"];
const NAV_ITEMS=["bind","notes","set","log"];
const NAV_MODES=[
 {id:"dynamic",name:"Динамическое меню",desc:"Компактная кнопка раскрывает панель вниз; разделы появляются по очереди."},
 {id:"topbar",name:"Верхняя панель",desc:"Все разделы постоянно видны в горизонтальной панели под заголовком."},
 {id:"sidebar",name:"Боковое меню",desc:"Вертикальная навигация слева с иконками и названиями разделов."},
 {id:"sidebar-compact",name:"Компактное боковое меню",desc:"Узкая боковая панель только со значками; названия появляются во всплывающих подсказках."}
];
const NAV_LABELS={bind:"Отыгровки",notes:"Заметки",set:"Настройки",log:"Журнал"};
const NAV_ICONS={bind:"edit",notes:"doc",set:"sliders",log:"book"};
const ACCENTS=[["Лаванда","#B8A4FF"],["Мята","#88D5B1"],["Персик","#F2A08F"],["Небо","#8FB4F5"],["Роза","#F29BB8"],["Янтарь","#F0B86E"]];
const UI_THEMES=[
 {id:"classic",name:"Classic",desc:"Исходный тёмный интерфейс Amazing Binder"},
 {id:"modern",name:"Modern",desc:"Более выразительные поверхности и мягкие контрасты"},
 {id:"compact",name:"Compact",desc:"Плотнее карточки, кнопки и расстояния"},
 {id:"minimal",name:"Minimal",desc:"Плоские поверхности и минимум декоративных границ"}
];
const UI_LAYOUTS=[
 {id:"standard",name:"Стандартная",desc:"Сбалансированная ширина боковых панелей"},
 {id:"wide",name:"Широкая",desc:"Больше места для списков и редактора"},
 {id:"compact",name:"Компактная",desc:"Узкие панели и более плотное рабочее пространство"}
];
const SET_TABS=[["keys","Клавиши","keyboard"],["sound","Звук","volume"],["chat","Чат","chat"],["vars","Переменные","braces"],["ov","Оверлей биндов","list"],["game","Игра","gamepad"],["look","Оформление","palette"],["data","Данные","folder"]];
let DRAFT=null,setTab="keys",cur="bind",logPg=0;
const clone=o=>JSON.parse(JSON.stringify(o));
const isDirty=()=>!!DRAFT&&(SET_KEYS.some(k=>DRAFT[k]!==S.cfg[k])||JSON.stringify(DRAFT.vars||{})!==JSON.stringify(S.vars||{})||SET_OBJ.some(k=>JSON.stringify(DRAFT[k])!==JSON.stringify(S.cfg[k])));
const soundLabel=c=>c.soundFile?c.soundFile.split(/[\\/]/).pop():"встроенный звук";
function applyAccent(c){document.documentElement.style.setProperty("--acc",c||"#B8A4FF")}
function applyUiStyle(theme,layout){
 const app=$("#app");if(!app)return;
 const t=UI_THEMES.some(x=>x.id===theme)?theme:"classic";
 const l=UI_LAYOUTS.some(x=>x.id===layout)?layout:"standard";
 app.dataset.uiTheme=t;app.dataset.uiLayout=l;
}
let navOpen=false;
function normalizeNavOrder(order){
 const src=Array.isArray(order)?order:[],out=[];
 src.forEach(id=>{if(NAV_ITEMS.includes(id)&&!out.includes(id))out.push(id)});
 NAV_ITEMS.forEach(id=>{if(!out.includes(id))out.push(id)});
 return out;
}
function applyNav(mode,order,open){
 const app=$("#app"),nav=$("#nav");if(!app||!nav)return;
 const m=NAV_MODES.some(x=>x.id===mode)?mode:"dynamic";
 const cfg=(typeof DRAFT!=="undefined"&&DRAFT)?DRAFT:S.cfg;
 const align=["left","center","right"].includes(cfg.navAlign)?cfg.navAlign:"left";
 const size=["compact","standard"].includes(cfg.navSize)?cfg.navSize:"compact";
 if(open!==undefined)navOpen=!!open;
 normalizeNavOrder(order===undefined?(cfg.navOrder||NAV_ITEMS):order).forEach(id=>{
  const el=$("#b-"+id);if(el){nav.append(el);el.title=NAV_LABELS[id]||"Раздел";el.setAttribute("aria-label",NAV_LABELS[id]||"Раздел")}
 });
 app.dataset.navMode=m;app.dataset.navAlign=align;app.dataset.navSize=size;
 nav.classList.toggle("open",m!=="dynamic"||navOpen);
 const trigger=$("#nav-toggle");
 if(trigger){trigger.hidden=m!=="dynamic";trigger.classList.toggle("open",m==="dynamic"&&navOpen);trigger.setAttribute("aria-expanded",m==="dynamic"&&navOpen?"true":"false")}
}
function openDraft(){DRAFT=clone(S.cfg);DRAFT.navOrder=normalizeNavOrder(DRAFT.navOrder);DRAFT.vars=clone(S.vars||{})}
function discardDraft(){DRAFT=null;applyAccent(S.cfg.accent);applyUiStyle(S.cfg.uiTheme,S.cfg.uiLayout);applyNav(S.cfg.navMode,S.cfg.navOrder)}
function updDirty(){
 const d=isDirty(),e=$("#dirty"),b=$("#set-save");
 if(e)e.textContent=d?"Есть несохранённые изменения":"";
 if(b)b.classList.toggle("off",!d);
}
function saveDraft(){
 if(!DRAFT)return;
 if(!isDirty()){toast("Изменений нет");return}
 SET_KEYS.forEach(k=>{S.cfg[k]=DRAFT[k]});S.vars=clone(DRAFT.vars||{});SET_OBJ.forEach(k=>{S.cfg[k]=clone(DRAFT[k])});
 applyAccent(S.cfg.accent);applyUiStyle(S.cfg.uiTheme,S.cfg.uiLayout);applyNav(S.cfg.navMode,S.cfg.navOrder);touch();renderKeys();renderHL();renderPrev();updDirty();
 toast("Настройки сохранены");
}
function go(p,force){
 if(cur==="notes"&&p!=="notes"&&notesReady&&!notesLoadError){
  ntFlush();clearTimeout(ntT);post("notes-save",JSON.stringify(NOTES));
 }
 if(cur==="set"&&p!=="set"&&!force&&isDirty()){
  dlg("Несохранённые изменения",h("div",{text:"В настройках есть изменения, которые ещё не сохранены."}),
   [{t:"Не сохранять",f:()=>{discardDraft();go(p,true)}},{t:"Сохранить",c:"pri",f:()=>{saveDraft();go(p,true)}}]);
  return;
 }
 if(cur==="set"&&p!=="set")discardDraft();
 cur=p;
 if(S.cfg.navMode==="dynamic")applyNav(S.cfg.navMode,S.cfg.navOrder,false);
 $$(".page").forEach(x=>x.classList.toggle("on",x.id==="p-"+p));
 $$(".nav .ni[data-p]").forEach(x=>x.classList.toggle("on",x.dataset.p===p));
 if(p==="set"){openDraft();renderSettings()}
 if(p==="log")renderLog();
 if(p==="notes")renderNotes();
}
function tgl(val,onch){
 const i=h("input",{type:"checkbox"});i.checked=!!val;
 const t=h("span",{class:"tv",text:i.checked?"Вкл.":"Выкл."});
 i.onchange=()=>{t.textContent=i.checked?"Вкл.":"Выкл.";onch(i.checked)};
 return h("label",{class:"tg"},[i,h("span",{class:"sw"}),t]);
}
function setCard(title,sub,rows){return h("div",{class:"card"},[h("h3",{text:title}),sub?h("div",{class:"sub",text:sub}):null].concat(rows))}
function srow(label,el,hint){return h("div",{class:"srow"},[h("label",{text:label}),h("div",{class:"rr"},[].concat(el)),hint?h("div",{class:"shint",text:hint}):null])}
function capKey(input,field,single){
 let capturing=false;
 const stop=()=>{capturing=false;input.classList.remove("cap");input.value=prettyKey(DRAFT[field])};
 const start=()=>{if(capturing)return;capturing=true;input.classList.add("cap");input.value="Выберите кнопку (Esc — отмена)"};
 const done=k=>{DRAFT[field]=k;capturing=false;input.classList.remove("cap");input.value=prettyKey(k);updDirty()};
 const apply=k=>{
  const plain=k.replace(/^[\^!+#]+/,""),hasMod=k!==plain;
  const special=["keyToggle","keyResume","keyStop","keySecPrev","keySecNext"];
  if(single){
   if(hasMod){toast("Для этой клавиши сочетания не подходят: нажмите одну клавишу");return}
   if(special.some(f=>String(DRAFT[f]||"").toLowerCase()===String(k).toLowerCase())){toast("Эта клавиша занята служебным действием биндера");return}
   done(k);return;
  }
  if(!hasMod&&(/^[a-z0-9]$/.test(plain)||["Space","Backspace","Tab","Delete","NumpadEnter"].includes(plain))){toast("Нужна непечатная клавиша: F-клавиша, Insert, Home и т. п., либо сочетание с Ctrl, Alt или Shift");return}
  if(field==="keyToggle"&&!hasMod&&/^Numpad/.test(plain)){toast("Для показа окна не подходят клавиши Numpad без Ctrl, Alt или Shift: они нужны для ввода цифр");return}
  if(special.filter(f=>f!==field).some(f=>String(DRAFT[f]||"").toLowerCase()===String(k).toLowerCase())){toast("Эта клавиша уже назначена на другое служебное действие");return}
  const bindConflict=S.tags.flatMap(t=>t.scripts.map(s=>({s,t}))).find(x=>String(x.s.key||"").toLowerCase()===String(k).toLowerCase());
  if(bindConflict){toast("Клавиша "+prettyKey(k)+" уже назначена на «"+bindConflict.s.name+"» в разделе «"+bindConflict.t.name+"»");return}
  done(k);
 };
 input.addEventListener("click",start);
 input.addEventListener("blur",()=>{if(capturing)stop()});
 input.addEventListener("keydown",e=>{
  if(!capturing){if(e.key==="Enter"||e.key===" "){e.preventDefault();start()}return}
  e.preventDefault();e.stopPropagation();
  if(e.key==="Escape"){stop();return}
  if(["Control","Shift","Alt","Meta"].includes(e.key))return;
  const k=keyName(e);
  if(!k){toast("Эта клавиша не поддерживается");return}
  apply((e.ctrlKey?"^":"")+(e.altKey?"!":"")+(e.shiftKey?"+":"")+k);
 });
 input.addEventListener("mousedown",e=>{if(capturing&&!single&&(e.button===3||e.button===4||e.button===1)){e.preventDefault();apply(e.button===3?"XButton1":e.button===4?"XButton2":"MButton")}});
}
function renderKeys(){
 const b=$("#keys");b.innerHTML="";
 [["toggle","показать или скрыть"],["resume","продолжить паузу"],["stop","остановить отыгровку"],["secPrev","раздел оверлея вверх"],["secNext","раздел оверлея вниз"]].forEach(a=>b.append(h("div",{},[h("kbd",{text:kn(a[0])}),a[1]])));
 $("#b-min").title=fillK("Скрыть оверлей (@toggle@)");
}
const SETTAB={
 keys:()=>{
  const mk=(label,field,def,hint)=>{
   const i=h("input",{class:"in",type:"text",readonly:true,style:"width:240px",title:"Нажмите клавишу, сочетание или боковую кнопку мыши"});
   i.value=prettyKey(DRAFT[field]);capKey(i,field,false);
   const r=h("div",{class:"btn",title:"Вернуть "+prettyKey(def),onclick:()=>{
    if(["keyToggle","keyResume","keyStop","keySecPrev","keySecNext"].filter(f=>f!==field).some(f=>DRAFT[f]===def)){toast("Клавиша "+prettyKey(def)+" уже занята другим действием");return}
    DRAFT[field]=def;i.value=prettyKey(def);updDirty()}},[ic("rotate",15)]);
   return srow(label,[i,r],hint);
  };
  return[setCard("Служебные клавиши","Нажмите на поле и выберите кнопку: F-клавишу, Insert, Home и т. п., сочетание с Ctrl, Alt или Shift либо боковую кнопку мыши. Esc отменяет выбор. Эти клавиши работают поверх игры.",[
   mk("Показать или скрыть окно","keyToggle","Insert"),
   mk("Продолжить после паузы","keyResume","F2","Работает только пока отыгровка ждёт продолжения."),
   mk("Остановить отыгровку","keyStop","F12","Работает только во время отыгровки."),
   mk("Раздел оверлея вверх","keySecPrev","PgUp","Переключает раздел в оверлее биндов, пока он виден в игре. В чате и вне оверлея клавиша работает как обычно."),
   mk("Раздел оверлея вниз","keySecNext","PgDn","То же в обратную сторону.")])];
 },
 sound:()=>{
  const sf=h("div",{class:"sfile",id:"sfile",text:soundLabel(DRAFT)});
  return[setCard("Звук нажатий","Короткий звук при нажатии на кнопки интерфейса.",[
   srow("Звук нажатий кнопок",tgl(DRAFT.sound!==false,v=>{DRAFT.sound=v;updDirty()})),
   srow("Файл звука",[sf,
    h("div",{class:"btn","data-nosound":true,onclick:()=>post("pickwav")},[ic("folder",15),"Выбрать WAV"]),
    h("div",{class:"btn",onclick:()=>{DRAFT.soundFile="";sf.textContent=soundLabel(DRAFT);updDirty()}},[ic("rotate",15),"Сбросить"]),
    h("div",{class:"btn","data-nosound":true,title:"Проверить звук",onclick:testSound},[ic("play",15)])],
    "Подойдёт любой короткий файл .wav. Выбранный файл копируется в папку настроек.")])];
 },
 chat:()=>{
  const du=()=>DRAFT.defDelayUnit||"ms";
  const dd=h("input",{class:"in",type:"number",min:"0",step:"any",style:"width:120px"});
  const dsel=h("select",{class:"in"},[["ms","мс"],["s","сек"],["min","мин"]].map(x=>h("option",{value:x[0],text:x[1]})));dsel.value=du();
  const showDD=()=>{dd.value=Math.round(DRAFT.defDelay/UF[du()]*100)/100};showDD();
  const ow=h("input",{class:"in",type:"number",min:"0",step:"10",style:"width:120px"});ow.value=DRAFT.openWait;
  const ck=h("input",{class:"in",type:"text",readonly:true,style:"width:120px",title:"Нажмите клавишу, которой в игре открывается чат"});ck.value=DRAFT.chatKey;capKey(ck,"chatKey",true);
  dd.onchange=()=>{let v=Math.round(Math.max(0,parseFloat(String(dd.value).replace(",","."))||0)*UF[du()]);if(DRAFT.strict)v=Math.max(v,MINMS);DRAFT.defDelay=v;showDD();updDirty()};
  dsel.onchange=()=>{DRAFT.defDelayUnit=dsel.value;showDD();updDirty()};
  ow.onchange=()=>{DRAFT.openWait=Math.max(0,parseInt(ow.value,10)||0);updDirty()};
  return[setCard("Отправка в чат","Как биндер вводит строки в игровой чат.",[
   srow("Строгий режим 3000 мс",tgl(DRAFT.strict,v=>{DRAFT.strict=v;if(v&&DRAFT.defDelay<MINMS){DRAFT.defDelay=MINMS;showDD()}updDirty()}),"Не даёт поставить задержку меньше 3 секунд и пропускает строки /cuff и /deject."),
   srow("Интервал по умолчанию",[dd,dsel],"Используется между строками, если между ними нет тега <time>. Единицу можно выбрать: мс, сек или мин."),
   srow("Клавиша открытия чата",ck),
   srow("Пауза после открытия чата, мс",ow)])];
 },
 game:()=>{
  const gx=h("input",{class:"in",id:"gx",type:"text",placeholder:"например: gta_sa.exe",style:"width:260px"});gx.value=DRAFT.gameExe;
  gx.oninput=()=>{DRAFT.gameExe=gx.value.trim();updDirty()};
  return[setCard("Игра","Бинды срабатывают только в окне этой игры.",[
   srow("Процесс игры",[gx,h("div",{class:"btn",onclick:()=>{post("detect");toast("Скройте оверлей (@toggle@) и кликните в игру: окно определится через 6 секунд")}},[ic("gamepad",15),"Определить"])],
    "Можно указать несколько процессов через запятую. Если поле пустое, бинды работают в любом окне, поэтому лучше указать игру.")])];
 },
 vars:()=>{
  const box=h("div",{});
  const keyOf=n=>Object.keys(DRAFT.vars).find(k=>k.toLowerCase()===n.toLowerCase());
  const names=()=>{const set=new Map();Object.keys(DRAFT.vars).forEach(k=>set.set(k.toLowerCase(),k));S.tags.forEach(t=>t.scripts.forEach(sc=>varNames(sc.text).forEach(n=>{if(!set.has(n.toLowerCase()))set.set(n.toLowerCase(),n)})));return[...set.values()]};
  const usedIn=n=>S.tags.reduce((a,t)=>a+t.scripts.filter(sc=>varNames(sc.text).some(x=>x.toLowerCase()===n.toLowerCase())).length,0);
  const fill=()=>{
   box.innerHTML="";
   const ns=names();
   if(!ns.length)box.append(h("div",{class:"shint",text:"Переменных пока нет. Вставьте в отыгровку, например, {звание}: при первом запуске скрипт спросит значение."}));
   ns.forEach(n=>{
    const inp=h("input",{class:"in",type:"text",style:"width:280px",placeholder:"значение не задано"});inp.value=keyOf(n)?DRAFT.vars[keyOf(n)]:"";
    inp.oninput=()=>{DRAFT.vars[keyOf(n)||n]=inp.value;updDirty()};
    const del=h("div",{class:"btn",title:"Забыть значение",onclick:()=>{const k=keyOf(n);if(k)delete DRAFT.vars[k];fill();updDirty()}},[ic("trash",15)]);
    box.append(srow("{"+n+"}, отыгровок: "+usedIn(n),[inp,del]));
   });
  };
  fill();
  const nn=h("input",{class:"in",type:"text",maxlength:"24",placeholder:"название, например: звание",style:"width:200px"});
  const nv=h("input",{class:"in",type:"text",placeholder:"значение",style:"width:240px"});
  const add=h("div",{class:"btn",onclick:()=>{
   const n=nn.value.trim();
   if(!/^[\p{L}\p{N}_]{1,24}$/u.test(n)){toast("Название: буквы, цифры и _ без пробелов, до 24 символов");return}
   if(n.toLowerCase()==="id"){toast("{id} зарезервировано под номер игрока");return}
   DRAFT.vars[keyOf(n)||n]=nv.value;nn.value="";nv.value="";fill();updDirty()}},[ic("plus",15),"Добавить"]);
  return[
   setCard("Запрос значений","Переменная вида {звание} подставляет в отыгровку ваш текст. Значение запоминается, поэтому саму отыгровку менять не нужно.",[
    srow("Переспрашивать при каждом запуске",tgl(DRAFT.confirmVars!==false,v=>{DRAFT.confirmVars=v;updDirty()}),"Вкл.: если значение уже есть, перед запуском появится окно с вопросом, оставить значение или изменить. Выкл.: окно появится, только когда значения ещё нет.")]),
   setCard("Сохранённые значения","Здесь можно поменять значение заранее, например при повышении.",[box]),
   setCard("Новая переменная","Её можно создать заранее и потом вставить в отыгровку кнопкой «Переменная».",[srow("Название и значение",[nn,nv,add])])
  ];
 },
 ov:()=>{
  const o=DRAFT.ov,refs=[];
  const prev=h("div",{class:"ovprev"}),mock=h("div",{class:"ovmock"}),info=h("div",{class:"shint"}),stylesBox=h("div",{class:"presets"});
  const SAMPLE=[{id:"a",name:"Общее",items:[{key:"F1",name:"Админ меню"},{key:"F2",name:"Вип меню"}]},{id:"b",name:"Общее 2",items:[{key:"^3",name:"Жалоба"}]}];
  const updInfo=()=>{
   const a=OV_ANCHORS.find(x=>x[0]===o.anchor);
   info.textContent=o.anchor==="custom"?"Свободное положение"+(o.x>=0?": x "+o.x+", y "+o.y:"")+". Перетащите табличку в схеме экрана или нажмите «Настроить положение».":"Точка экрана: "+(a?a[1]:"")+(o.dx||o.dy?", сдвиг "+(o.dx||0)+" / "+(o.dy||0)+" px":"")+". Точный сдвиг: перетащите табличку мышью в схеме экрана.";
  };
  const redraw=()=>{drawOvPrev(prev,o);drawOvMock(mock,o,()=>{updInfo();updDirty()});updInfo();updDirty()};
  const fillStyles=()=>{
   stylesBox.innerHTML="";
   OV_STYLES.forEach(st=>{
    const o2=st.id==="custom"?o:{...o,...st.p},pv=h("div",{class:"pv2"});pv.append(ovInner(o2,SAMPLE,"a"));
    stylesBox.append(h("div",{class:"pst"+(o.style===st.id?" on":""),onclick:()=>{if(st.id!=="custom")Object.assign(o,st.p);o.style=st.id;refs.forEach(f=>f());fillStyles();redraw()}},[pv,h("div",{class:"pn",text:st.name})]));
   });
  };
  const custom=()=>{if(o.style!=="custom"){o.style="custom";fillStyles()}};
  const chips=(key,items,st)=>{
   const box=h("div",{class:"chips"});
   const fill=()=>{box.innerHTML="";items.forEach(it=>box.append(h("div",{class:"chip"+(o[key]===it[0]?" on":""),onclick:()=>{o[key]=it[0];if(st)custom();fill();redraw()}},[h("span",{text:it[1]})])))};
   fill();refs.push(fill);return box;
  };
  const tog=(key,st,after)=>{
   const el=tgl(o[key],v=>{o[key]=v;if(st)custom();if(after)after();redraw()});
   refs.push(()=>{const i=el.querySelector("input"),t=el.querySelector(".tv");if(i){i.checked=!!o[key];if(t)t.textContent=o[key]?"Вкл.":"Выкл."}});
   return el;
  };
  const sl=(label,key,min,max,unit)=>{
   const v=h("span",{class:"sv",text:o[key]+unit});
   const i=h("input",{type:"range",min:String(min),max:String(max),step:"1"});i.value=o[key];
   i.oninput=()=>{o[key]=+i.value;v.textContent=o[key]+unit;redraw()};
   refs.push(()=>{i.value=o[key];v.textContent=o[key]+unit});
   return srow(label,[i,v]);
  };
  const col=(key,label)=>{const i=h("input",{type:"color"});i.value=o[key];i.oninput=()=>{o[key]=i.value;custom();redraw()};refs.push(()=>{i.value=o[key]});return srow(label,i)};
  const font=h("select",{class:"in"},["Cascadia Mono","Consolas","Segoe UI"].map(f=>h("option",{value:f,text:f})));
  font.value=o.font;font.onchange=()=>{o.font=font.value;redraw()};
  const secBox=h("div",{class:"chips"});
  const fillSec=()=>{
   secBox.innerHTML="";
   if(o.showAll||o.onlyCur){secBox.style.display="none";return}
   secBox.style.display="flex";
   S.tags.forEach(t=>secBox.append(h("div",{class:"chip"+(o.sections.includes(t.id)?" on":""),onclick:()=>{const k=o.sections.indexOf(t.id);if(k<0)o.sections.push(t.id);else o.sections.splice(k,1);fillSec();redraw()}},[h("span",{text:t.name})])));
  };
  refs.push(fillSec);
  const grid=h("div",{class:"anch"});
  const fillGrid=()=>{
   grid.innerHTML="";
   ["tl","tc","tr","ml",null,"mr","bl","bc","br"].forEach(a=>grid.append(a?h("i",{class:o.anchor===a?"on":"",title:OV_ANCHORS.find(x=>x[0]===a)[1],onclick:()=>{o.anchor=a;fillGrid();redraw()}}):h("i",{class:"blank"})));
  };
  refs.push(fillGrid);
  const freeBtn=h("div",{class:"chip"+(o.anchor==="custom"?" on":""),onclick:()=>{o.anchor=o.anchor==="custom"?"br":"custom";fillGrid();freeBtn.classList.toggle("on",o.anchor==="custom");redraw()}},[h("span",{text:"Свободное положение"})]);
  refs.push(()=>freeBtn.classList.toggle("on",o.anchor==="custom"));
  fillGrid();fillSec();fillStyles();redraw();
  const left=h("div",{},[
   setCard("Оверлей биндов","Список назначенных клавиш поверх игры: фон прозрачный, клики проходят сквозь него.",[
    srow("Включить оверлей",tog("enabled",false)),
    srow("Показывать всегда",tog("always",false),"Выкл.: оверлей виден только когда активно окно игры."),
    srow("Переключение разделов клавишами",tog("secKeys",false),"Клавиши назначаются в «Клавиши»: по умолчанию PgUp и PgDn. В чате и вне оверлея они работают как обычно.")]),
   setCard("Расположение","Выберите точку экрана или оставьте свободное положение.",[
    srow("Точка экрана",[grid,freeBtn]),
    h("div",{class:"shint",style:"margin-top:8px"},[info]),
    srow("",[
     h("div",{class:"btn pri",onclick:()=>{if(isDirty()){toast("Сначала сохраните настройки");return}post("ov-drag-start")}},[ic("grip",15),"Настроить положение"]),
     h("div",{class:"btn",onclick:()=>{o.dx=0;o.dy=0;o.x=-1;o.y=-1;redraw()}},[ic("rotate",15),"Сбросить сдвиг"])])]),
   setCard("Стиль","Готовые стили. Любое изменение ниже превращает стиль в «Свой».",[stylesBox]),
   setCard("Вид","",[
    srow("Раскладка",chips("layout",[["column","столбиком"],["row","строкой"],["compact","компактно"]],true)),
    srow("Размер",chips("size",[["S","S"],["M","M"],["L","L"],["XL","XL"]],false)),
    srow("Клавиша",chips("keyStyle",[["badge","плашка"],["bracket","[скобки]"],["plain","текст"]],true)),
    srow("Подложка",chips("backdrop",[["none","без подложки"],["panel","плашка"],["pill","капсулы"]],true),"Прозрачность оверлея задаётся ползунком ниже и действует на всё сразу."),
    sl("Размер шрифта клавиши","fsKey",8,20," px"),sl("Размер шрифта названия","fsName",8,20," px"),srow("Шрифт",font),
    sl("Отступ между строками","gap",0,20," px"),sl("Прозрачность оверлея","opacity",50,100," %")]),
   setCard("Что показывать","",[
    srow("Все разделы",tog("showAll",false,fillSec)),
    srow("Только текущий раздел",tog("onlyCur",false,fillSec),"Текущий раздел: тот, что открыт в окне «Отыгровки» (его же переключают клавиши разделов)."),
    srow("Названия разделов",tog("heads",true),"Над бинд-ами каждого раздела показывается его название, бинды идут с отступом."),
    srow("Разделы",secBox)]),
   setCard("Цвета","",[col("colKey","Клавиша"),col("colName","Название бинда"),col("colBadge","Плашка клавиши"),col("colHead","Название раздела"),col("colPanel","Подложка")])
  ]);
  const right=h("div",{style:"position:sticky;top:0;align-self:start"},[h("div",{class:"sub",text:"Предпросмотр"}),prev,h("div",{class:"sub",style:"margin-top:14px",text:"Схема экрана"}),mock]);
  return[h("div",{class:"ovwrap"},[left,right])];
 },
 look:()=>{
  const themeBox=h("div",{class:"ui-theme-grid"});
  const layoutBox=h("div",{class:"ui-layout-grid"});
  const navModeBox=h("div",{class:"ui-nav-grid"});
  const navAlignBox=h("div",{class:"ui-nav-grid"});
  const navSizeBox=h("div",{class:"ui-nav-grid"});
  const navOrderBox=h("div",{class:"ui-nav-order"});
  const fillNavModes=()=>{
   navModeBox.innerHTML="";
   NAV_MODES.forEach(m=>{
    const tile=h("div",{class:"ui-nav-card"+(DRAFT.navMode===m.id?" on":""),role:"button",tabindex:"0",title:m.desc,onclick:()=>pickNavMode(m.id),onkeydown:e=>{if(e.key==="Enter"||e.key===" "){e.preventDefault();pickNavMode(m.id)}}});
    const demo=h("div",{class:"ui-nav-demo nav-demo-"+m.id},[
     h("span",{class:"nav-demo-brand"}),
     h("span",{class:"nav-demo-links"},[h("i"),h("i"),h("i")])
    ]);
    tile.append(demo,h("div",{class:"ui-layout-name",text:m.name}),h("div",{class:"ui-theme-desc",text:m.desc}));
    navModeBox.append(tile);
   });
  };
  const pickNavMode=id=>{DRAFT.navMode=id;applyNav(DRAFT.navMode,DRAFT.navOrder);fillNavModes();updDirty()};
  const fillNavAlign=()=>{
   navAlignBox.innerHTML="";
   [{id:"left",name:"Слева",desc:"Кнопки начинаются от левого края."},{id:"center",name:"По центру",desc:"Кнопки собраны в центре панели."},{id:"right",name:"Справа",desc:"Кнопки прижаты к правому краю."}].forEach(a=>{
    const tile=h("div",{class:"ui-nav-card"+(DRAFT.navAlign===a.id?" on":""),role:"button",tabindex:"0",title:a.desc,onclick:()=>pickNavAlign(a.id),onkeydown:e=>{if(e.key==="Enter"||e.key===" "){e.preventDefault();pickNavAlign(a.id)}}},[
     h("div",{class:"ui-nav-demo nav-align-demo nav-align-"+a.id},[h("span",{class:"nav-demo-links"},[h("i"),h("i"),h("i")])]),
     h("div",{class:"ui-layout-name",text:a.name}),h("div",{class:"ui-theme-desc",text:a.desc})
    ]);navAlignBox.append(tile);
   });
  };
  const pickNavAlign=id=>{DRAFT.navAlign=id;applyNav(DRAFT.navMode,DRAFT.navOrder);fillNavAlign();updDirty()};
  const fillNavSize=()=>{
   navSizeBox.innerHTML="";
   [{id:"compact",name:"Компактные",desc:"Ниже и уже, меньше внутренних отступов."},{id:"standard",name:"Стандартные",desc:"Кнопки крупнее, с дополнительными отступами."}].forEach(a=>{
    const tile=h("div",{class:"ui-nav-card"+(DRAFT.navSize===a.id?" on":""),role:"button",tabindex:"0",title:a.desc,onclick:()=>pickNavSize(a.id),onkeydown:e=>{if(e.key==="Enter"||e.key===" "){e.preventDefault();pickNavSize(a.id)}}},[
     h("div",{class:"ui-nav-demo nav-size-demo nav-size-"+a.id},[h("span",{class:"nav-demo-links"},[h("i"),h("i"),h("i")])]),
     h("div",{class:"ui-layout-name",text:a.name}),h("div",{class:"ui-theme-desc",text:a.desc})
    ]);navSizeBox.append(tile);
   });
  };
  const pickNavSize=id=>{DRAFT.navSize=id;applyNav(DRAFT.navMode,DRAFT.navOrder);fillNavSize();updDirty()};
  const fillNavOrder=()=>{
   navOrderBox.innerHTML="";
   DRAFT.navOrder=normalizeNavOrder(DRAFT.navOrder);
   DRAFT.navOrder.forEach((id,index)=>{
    const row=h("div",{class:"ui-nav-order-row"},[
     h("span",{class:"ui-nav-order-index",text:String(index+1)}),
     ic(NAV_ICONS[id],17),
     h("span",{class:"ui-nav-order-name",text:NAV_LABELS[id]}),
     h("div",{class:"ui-nav-order-actions"},[
      h("div",{class:"ib"+(index===0?" disabled":""),title:"Переместить выше",role:"button",tabindex:index===0?-1:0,onclick:()=>moveNavItem(index,-1),onkeydown:e=>{if(e.key==="Enter"||e.key===" "){e.preventDefault();moveNavItem(index,-1)}}},[h("span",{text:"↑"})]),
      h("div",{class:"ib"+(index===DRAFT.navOrder.length-1?" disabled":""),title:"Переместить ниже",role:"button",tabindex:index===DRAFT.navOrder.length-1?-1:0,onclick:()=>moveNavItem(index,1),onkeydown:e=>{if(e.key==="Enter"||e.key===" "){e.preventDefault();moveNavItem(index,1)}}},[h("span",{text:"↓"})])
     ])
    ]);
    navOrderBox.append(row);
   });
  };
  const moveNavItem=(index,delta)=>{
   const next=index+delta;if(next<0||next>=DRAFT.navOrder.length)return;
   const order=DRAFT.navOrder.slice();[order[index],order[next]]=[order[next],order[index]];
   DRAFT.navOrder=order;fillNavOrder();applyNav(DRAFT.navMode,DRAFT.navOrder);updDirty();
  };
  const fillThemes=()=>{
   themeBox.innerHTML="";
   UI_THEMES.forEach(t=>{
    const tile=h("div",{class:"ui-theme-card"+(DRAFT.uiTheme===t.id?" on":""),role:"button",tabindex:"0",title:t.desc,onclick:()=>pickTheme(t.id),onkeydown:e=>{if(e.key==="Enter"||e.key===" "){e.preventDefault();pickTheme(t.id)}}});
    const demo=h("div",{class:"ui-theme-demo demo-"+t.id},[
     h("span",{class:"demo-side"}),
     h("span",{class:"demo-main"},[
      h("i"),h("i"),h("i")
     ])
    ]);
    tile.append(demo,h("div",{class:"ui-theme-name",text:t.name}),h("div",{class:"ui-theme-desc",text:t.desc}));
    themeBox.append(tile);
   });
  };
  const pickTheme=id=>{DRAFT.uiTheme=id;applyUiStyle(DRAFT.uiTheme,DRAFT.uiLayout);fillThemes();updDirty()};
  const fillLayouts=()=>{
   layoutBox.innerHTML="";
   UI_LAYOUTS.forEach(l=>{
    const tile=h("div",{class:"ui-layout-card"+(DRAFT.uiLayout===l.id?" on":""),role:"button",tabindex:"0",title:l.desc,onclick:()=>pickLayout(l.id),onkeydown:e=>{if(e.key==="Enter"||e.key===" "){e.preventDefault();pickLayout(l.id)}}},[
     h("div",{class:"ui-layout-preview layout-"+l.id},[
      h("i"),h("i"),h("i")
     ]),
     h("div",{class:"ui-layout-name",text:l.name}),
     h("div",{class:"ui-theme-desc",text:l.desc})
    ]);
    layoutBox.append(tile);
   });
  };
  const pickLayout=id=>{DRAFT.uiLayout=id;applyUiStyle(DRAFT.uiTheme,DRAFT.uiLayout);fillLayouts();updDirty()};
  fillThemes();fillLayouts();fillNavModes();fillNavAlign();fillNavSize();fillNavOrder();
  const row=h("div",{class:"sws"});
  const cu=h("input",{type:"color",title:"Свой цвет"});cu.value=DRAFT.accent;
  const mark=()=>$$('.swatch',row).forEach(n=>n.classList.toggle("on",n.dataset.c.toLowerCase()===String(DRAFT.accent).toLowerCase()));
  const pick=c=>{DRAFT.accent=c;applyAccent(c);cu.value=c;mark();updDirty()};
  cu.oninput=e=>pick(e.target.value);
  ACCENTS.forEach(a=>row.append(h("div",{class:"swatch",title:a[0],"data-c":a[1],style:"background:"+a[1],onclick:()=>pick(a[1])})));
  mark();
  return[
   setCard("Стиль интерфейса","Оформление основного окна Amazing Binder. Предпросмотр применяется сразу; для сохранения нажмите «Сохранить настройки».",[themeBox]),
   setCard("Компоновка интерфейса","Меняет ширину рабочих панелей и плотность пространства. Не влияет на расположение оверлея биндов.",[layoutBox]),
   setCard("Навигация","Выберите, как открывать основные разделы. Компактное боковое меню показывает только значки; названия разделов доступны при наведении. Кнопка «Обучение» всегда остаётся отдельно в заголовке.",[navModeBox]),
   setCard("Выравнивание кнопок","Для горизонтального меню можно выбрать левое, центральное или правое выравнивание. Логотип Amazing Binder в заголовке центрируется независимо.",[navAlignBox]),
   setCard("Размер кнопок навигации","Компактный вариант уменьшает высоту и отступы кнопок, чтобы панель выглядела легче.",[navSizeBox]),
   setCard("Порядок разделов","Перемещайте разделы стрелками. Новый порядок применяется к меню и сохраняется в текущем профиле.",[navOrderBox]),
   setCard("Акцентный цвет","Цвет кнопок, выделений и значков. Работает поверх выбранного стиля.",[srow("Готовые цвета",row),srow("Свой цвет",cu)]),
   setCard("Анимация обучения","Настройка визуальных переходов помощника. Можно отключить сложные движения капли и курсора.",[
    srow("Уменьшенная анимация",tgl(DRAFT.tutorialReducedMotion===true,v=>{DRAFT.tutorialReducedMotion=v;updDirty()}),"Вкл.: быстрые переходы без перелёта капли и плавного перемещения курсора. Для этого же учитывается системный параметр уменьшения анимации.")])
  ];
 },
 data:()=>[setCard("Хранение данных","Настройки, звуки и резервные копии лежат в папке «Документы\\AmazingBinder».",[
  srow("Папка",h("div",{class:"btn",onclick:()=>post("opendata")},[ic("folder",15),"Открыть папку с настройками"])),
  srow("Резервная копия",h("div",{class:"btn",onclick:()=>{if(notesReady&&!notesLoadError){ntFlush();clearTimeout(ntT);post("notes-save",JSON.stringify(NOTES))}post("save",JSON.stringify(S));post("backup")}},[ic("save",15),"Создать резервную копию настроек и заметок"]),"В папку backup сохраняются настройки активного профиля и отдельная копия notes.json."),
  srow("Отрисовка окна",h("div",{class:"btn",onclick:()=>{post("resetrender");toast("Скрипт перезапустится и заново подберёт режим отрисовки")}},[ic("rotate",15),"Подобрать режим отрисовки заново"]),"Нужно, только если интерфейс стал пустым или рисуется неверно. То же делает сочетание Ctrl+Shift+F10.")])]
};
function renderSettings(){
 if(!DRAFT)openDraft();
 const tabs=$("#set-tabs");tabs.innerHTML="";
 SET_TABS.forEach(t=>tabs.append(h("div",{class:"chip"+(t[0]===setTab?" on":""),onclick:()=>{setTab=t[0];renderSettings()}},[ic(t[2],16),h("span",{text:t[1]})])));
 const b=$("#set-body");b.innerHTML="";
 SETTAB[setTab]().forEach(c=>b.append(c));
 updDirty();
}
function renderLog(){
 const list=CHANGELOG.slice(0,MAX_LOG),pages=Math.max(1,Math.ceil(list.length/PER_PAGE));
 if(logPg>=pages)logPg=pages-1;
 $("#log-sub").textContent="Версия "+APP_VERSION+". Записей: "+list.length+" из "+MAX_LOG+", по "+PER_PAGE+" на странице.";
 const b=$("#log-body");b.innerHTML="";
 b.append(h("div",{class:"log-legend"},[
  h("span",{class:"added",text:"Добавлено"}),h("span",{class:"fixed",text:"Исправлено"}),h("span",{class:"removed",text:"Удалено"})
 ]));
 list.slice(logPg*PER_PAGE,(logPg+1)*PER_PAGE).forEach(e=>b.append(h("div",{class:"card"},[
  h("div",{class:"lg-head"},[h("span",{class:"badge",text:"v"+e.v}),h("span",{text:e.d})]),
  h("ul",{class:"lgl"},e.t.map(x=>{
   if(typeof x==="string")return h("li",{text:x});
   const labels={added:"ДОБАВЛЕНО",fixed:"ИСПРАВЛЕНО",removed:"УДАЛЕНО"};
   return h("li",{class:"log-item "+(x.type||"fixed")},[
    h("span",{class:"log-kind "+(x.type||"fixed"),text:labels[x.type]||"ИЗМЕНЕНО"}),
    h("span",{text:x.text||""})
   ]);
  }))])));
 const pg=$("#log-pager");pg.innerHTML="";
 pg.append(h("div",{class:"btn",text:"Назад",onclick:()=>{if(logPg>0){logPg--;renderLog()}}}));
 for(let i=0;i<pages;i++)pg.append(h("div",{class:"btn"+(i===logPg?" pri":""),text:String(i+1),onclick:()=>{logPg=i;renderLog()}}));
 pg.append(h("div",{class:"btn",text:"Далее",onclick:()=>{if(logPg<pages-1){logPg++;renderLog()}}}));
}

// ---------- профили ----------
let PROFILES={active:"default",list:[{id:"default",name:"Основной",color:"#B8A4FF"}]},PCOUNT={};
let GLOBAL_ONBOARDING_COMPLETED=false;
const PCOLORS=["#B8A4FF","#88D5B1","#F2A08F","#8FB4F5","#F29BB8","#F0B86E","#9AE66E","#E58FE0"];
const plural=(n,f)=>{const a=Math.abs(n)%100,b=a%10;return n+" "+(a>10&&a<20?f[2]:b>1&&b<5?f[1]:b===1?f[0]:f[2])};
const curProfile=()=>PROFILES.list.find(p=>p.id===PROFILES.active)||PROFILES.list[0];
const countScripts=p=>p.id===PROFILES.active?S.tags.reduce((a,t)=>a+t.scripts.length,0):(PCOUNT[p.id]||0);
function saveProfiles(){post("profiles-save",JSON.stringify(PROFILES))}
function renderProfBtn(){const p=curProfile();$("#prof-name").textContent=p.name;$("#prof-dot").style.background=p.color}
function openProfbar(){renderProfbar();$("#profback").classList.add("on");$("#profbar").classList.add("open")}
function hideCtx(){$("#ctxm").classList.remove("on")}
function closeProfbar(){$("#profback").classList.remove("on");$("#profbar").classList.remove("open");hideCtx()}
function renderProfbar(){
 const g=$("#profgrid");g.innerHTML="";
 PROFILES.list.forEach((p,i)=>{
  const act=p.id===PROFILES.active;
  g.append(h("div",{class:"pcard"+(act?" act":""),style:"--i:"+i,onclick:()=>{act?closeProfbar():switchProfile(p.id)},oncontextmenu:e=>{e.preventDefault();profMenu(e,p)}},[
   h("span",{class:"pdot",style:"background:"+p.color}),
   h("div",{class:"pinfo"},[h("div",{class:"pname",text:p.name}),h("div",{class:"pcnt",text:plural(countScripts(p),["отыгровка","отыгровки","отыгровок"])})]),
   act?ic("star",14):null]));
 });
 g.append(h("div",{class:"pcard add",style:"--i:"+PROFILES.list.length,onclick:newProfile},[ic("plus",16),h("span",{text:"Новый профиль"})]));
}
function profMenu(e,p){
 const m=$("#ctxm");m.innerHTML="";
 m.append(h("div",{onclick:()=>{hideCtx();editProfile(p)}},[ic("pencil",14),"Переименовать"]),h("div",{class:"dng",onclick:()=>{hideCtx();deleteProfile(p)}},[ic("trash",14),"Удалить"]));
 const r=$(".app").getBoundingClientRect();
 m.style.left=Math.max(4,Math.min(e.clientX-r.left,r.width-190))+"px";m.style.top=(e.clientY-r.top)+"px";m.classList.add("on");
}
function profDlg(p,cb){
 let color=p?p.color:PCOLORS[PROFILES.list.length%PCOLORS.length],copy=true;
 const inp=h("input",{class:"in",type:"text",maxlength:"24",style:"width:100%",placeholder:"Название профиля"});inp.value=p?p.name:"";
 const pal=h("div",{class:"pal"});
 const mark=()=>$$(".swatch",pal).forEach(n=>n.classList.toggle("on",n.dataset.c===color));
 PCOLORS.forEach(c=>pal.append(h("div",{class:"swatch","data-c":c,style:"background:"+c,onclick:()=>{color=c;mark()}})));
 mark();
 const kids=[inp,h("div",{class:"sub",style:"margin-top:12px",text:"Цвет"}),pal];
 if(!p)kids.push(srow("Скопировать данные текущего профиля",tgl(true,v=>{copy=v})));
 const close=dlg(p?"Профиль":"Новый профиль",h("div",{},kids),[{t:"Отмена"},{t:p?"Сохранить":"Создать",c:"pri",f:()=>{
  const n=inp.value.trim();
  if(!n){toast("Введите название профиля");return false}
  cb(n,color,copy);
 }}]);
 inp.addEventListener("keydown",e=>{if(e.key==="Enter"){const n=inp.value.trim();if(n){close();cb(n,color,copy)}}});
 setTimeout(()=>{inp.focus();inp.select()},60);
}
function newProfile(){
 profDlg(null,(name,color,copy)=>{
  const id="p"+uid().slice(0,9);
  clearTimeout(saveT);post("save",JSON.stringify(S));
  PROFILES.list.push({id,name,color});saveProfiles();
  post("profile-create",id+"\t"+(copy?1:0));
  switchProfile(id);
 });
}
function editProfile(p){profDlg(p,(name,color)=>{p.name=name;p.color=color;saveProfiles();renderProfBtn();renderProfbar()})}
function deleteProfile(p){
 if(PROFILES.list.length<2){toast("Нельзя удалить последний профиль");return}
 if(p.id===PROFILES.active){toast("Активный профиль удалить нельзя: сначала переключитесь на другой");return}
 askConfirm("Удалить профиль «"+p.name+"»? Его данные будут перемещены в папку backup.","Удалить",()=>{
  PROFILES.list=PROFILES.list.filter(x=>x!==p);saveProfiles();post("profile-delete",p.id);renderProfbar();
 });
}
function switchProfile(id){
 closeProfbar();
 if(id===PROFILES.active)return;
 DRAFT=null;
 clearTimeout(saveT);post("save",JSON.stringify(S));
 PROFILES.active=id;saveProfiles();
 post("profile-switch",id);
}

// ---------- перетаскивание разделов и отыгровок ----------
let justDragged=0;
function dragSort(e,itemEl,listEl,cls,arr,done){
 if(e.button!==0)return;
 e.preventDefault();e.stopPropagation();
 const startY=e.clientY;
 let on=false,ghost=null,offY=0,mark=null,idx=-1;
 const others=()=>Array.from(listEl.children).filter(c=>c.classList.contains(cls)&&c!==itemEl);
 const clearMark=()=>{if(mark){mark.classList.remove("ins-b","ins-a");mark=null}};
 const move=ev=>{
  if(!on){
   if(Math.abs(ev.clientY-startY)<4)return;
   on=true;
   const r=itemEl.getBoundingClientRect();offY=startY-r.top;
   ghost=itemEl.cloneNode(true);ghost.classList.add("ghost");
   ghost.style.cssText="position:fixed;left:"+r.left+"px;width:"+r.width+"px;top:"+r.top+"px;pointer-events:none;z-index:80";
   document.body.append(ghost);itemEl.classList.add("dragging");document.body.classList.add("sorting");
  }
  ghost.style.top=(ev.clientY-offY)+"px";
  const os=others();let k=os.length;
  for(let i=0;i<os.length;i++){const r=os[i].getBoundingClientRect();if(ev.clientY<r.top+r.height/2){k=i;break}}
  if(k!==idx||!mark){
   idx=k;clearMark();
   if(os.length){if(k<os.length){mark=os[k];mark.classList.add("ins-b")}else{mark=os[os.length-1];mark.classList.add("ins-a")}}
  }
 };
 const up=()=>{
  window.removeEventListener("pointermove",move);window.removeEventListener("pointerup",up);window.removeEventListener("pointercancel",up);
  if(!on)return;
  if(ghost)ghost.remove();
  itemEl.classList.remove("dragging");document.body.classList.remove("sorting");
  const os=others(),from=+itemEl.dataset.i;
  clearMark();justDragged=Date.now();
  const to=idx>=0&&idx<os.length?+os[idx].dataset.i:arr.length;
  const m=arr.splice(from,1)[0];
  arr.splice(to>from?to-1:to,0,m);
  done();
 };
 window.addEventListener("pointermove",move);window.addEventListener("pointerup",up);window.addEventListener("pointercancel",up);
}

// ---------- звук нажатий: играет внутри страницы (WebAudio) ----------
let AC=null,wavBuf={},wavPend={},pendTest="";
function audioCtx(){
 if(!AC){const C=window.AudioContext||window.webkitAudioContext;if(!C)return null;AC=new C()}
 if(AC.state==="suspended")AC.resume();
 return AC;
}
function beep(a){
 const t=a.currentTime,g=a.createGain();
 g.gain.setValueAtTime(.0001,t);g.gain.exponentialRampToValueAtTime(.35,t+.002);g.gain.exponentialRampToValueAtTime(.0001,t+.05);
 g.connect(a.destination);
 [2200,900].forEach((f,i)=>{const o=a.createOscillator();o.type="sine";o.frequency.value=f;const og=a.createGain();og.gain.value=i?.5:1;o.connect(og);og.connect(g);o.start(t);o.stop(t+.06)});
}
function ensureWav(path){if(!path||wavBuf[path]||wavPend[path])return;wavPend[path]=1;post("wavload",path)}
function playClick(file){
 const a=audioCtx();
 if(!a){post("click","");return}
 if(file){const b=wavBuf[file];if(b){const s=a.createBufferSource();s.buffer=b;s.connect(a.destination);s.start();return}ensureWav(file);return}
 beep(a);
}
function testSound(){
 const f=DRAFT?DRAFT.soundFile:S.cfg.soundFile;
 if(f&&!wavBuf[f]){pendTest=f;ensureWav(f);return}
 playClick(f);
}
function onWavData(p){
 const i=p.indexOf("\t"),path=p.slice(0,i),b64=p.slice(i+1);
 try{
  const bin=atob(b64),u=new Uint8Array(bin.length);
  for(let k=0;k<bin.length;k++)u[k]=bin.charCodeAt(k);
  audioCtx().decodeAudioData(u.buffer,buf=>{wavBuf[path]=buf;delete wavPend[path];if(pendTest===path){pendTest="";playClick(path)}},()=>{delete wavPend[path];toast("Не удалось прочитать WAV-файл")});
 }catch(e){delete wavPend[path]}
}

// ---------- оверлей биндов: предпросмотр ----------
const OV_ANCHORS=[["tl","сверху слева"],["tc","сверху по центру"],["tr","сверху справа"],["ml","слева по центру"],["mr","справа по центру"],["bl","снизу слева"],["bc","снизу по центру"],["br","снизу справа"]];
const OV_K={S:.85,M:1,L:1.2,XL:1.45};
const OV_STYLES=[
 {id:"classic",name:"Классика",p:{keyStyle:"badge",backdrop:"none",layout:"column",heads:false,colKey:"#F2F3F5",colName:"#F2F3F5",colBadge:"#2B2E35",colHead:"#B8A4FF",colPanel:"#16181D"}},
 {id:"minimal",name:"Минимал",p:{keyStyle:"plain",backdrop:"none",layout:"column",heads:false,colKey:"#B8A4FF",colName:"#F2F3F5"}},
 {id:"panel",name:"Плашка",p:{keyStyle:"badge",backdrop:"panel",layout:"column",heads:true,colKey:"#F2F3F5",colName:"#F2F3F5",colBadge:"#2B2E35",colHead:"#B8A4FF",colPanel:"#16181D"}},
 {id:"pills",name:"Капсулы",p:{keyStyle:"bracket",backdrop:"pill",layout:"column",heads:false,colKey:"#B8A4FF",colName:"#F2F3F5",colPanel:"#1B1D22"}},
 {id:"custom",name:"Свой"}
];
function ovGroups(o){
 const gs=[];
 S.tags.forEach(t=>{
  if(o.onlyCur){if(t.id!==S.sel.t)return}
  else if(!o.showAll&&!(o.sections||[]).includes(t.id))return;
  const items=t.scripts.filter(sc=>sc.key).map(sc=>({key:sc.key,name:sc.name}));
  if(items.length)gs.push({id:t.id,name:t.name,items});
 });
 return gs;
}
function ovInner(o,gs,curId){
 const k=OV_K[o.size]||1,fs=n=>Math.round(n*k*10)/10;
 const gap=Math.round(o.gap*(o.layout==="compact"?.5:1)*k);
 gs=gs||ovGroups(o);
 curId=curId===undefined?S.sel.t:curId;
 const el=h("div",{class:"ovin lay-"+o.layout+" bd-"+o.backdrop,style:"font-family:"+o.font+",sans-serif;opacity:"+(o.opacity/100)+(o.backdrop==="panel"?";background:"+o.colPanel:"")});
 if(!gs.length){el.append(h("div",{class:"shint",text:"Нет назначенных клавиш для показа"}));return el}
 gs.forEach(g=>{
  const grp=h("div",{class:"ovgrp",style:"margin-bottom:"+(o.heads&&o.layout!=="row"?Math.round(gap*1.4):0)+"px"});
  if(o.heads)grp.append(h("div",{class:"ovhd",style:"font-size:"+fs(o.fsName*1.08)+"px;color:"+(o.onlyCur||g.id===curId?o.colHead:"#8A93A6")+";margin-bottom:"+Math.round(gap*.8)+"px",text:g.name}));
  const body=h("div",{class:"ovbody",style:o.heads&&o.layout!=="row"?"padding-left:"+Math.round(14*k)+"px":""});
  g.items.forEach(b=>{
   const lab=ovKeyLabel(b.key);
   const kel=o.keyStyle==="badge"
    ?h("span",{class:"ovk",style:"font-size:"+fs(o.fsKey)+"px;background:"+(o.backdrop==="pill"?"transparent":o.colBadge)+";color:"+o.colKey,text:lab})
    :h("span",{class:"ovk2",style:"font-size:"+fs(o.fsKey)+"px;color:"+o.colKey,text:o.keyStyle==="bracket"?"["+lab+"]":lab});
   body.append(h("div",{class:"ovrow"+(o.backdrop==="pill"?" pill":""),style:"margin-bottom:"+(o.layout==="row"?0:gap)+"px;"+(o.backdrop==="pill"?"background:"+o.colPanel:"")},[kel,h("span",{class:"ovn",style:"font-size:"+fs(o.fsName)+"px;color:"+o.colName,text:b.name})]));
  });
  grp.append(body);el.append(grp);
 });
 return el;
}
function drawOvPrev(el,o){el.innerHTML="";el.append(ovInner(o))}
function ovBase(a,w,h){
 const M=24,MB=a==="br"?210:24,X={l:M,c:(1920-w)/2,r:1920-w-M},Y={t:M,m:(1080-h)/2,b:1080-h-MB};
 const m={tl:[X.l,Y.t],tc:[X.c,Y.t],tr:[X.r,Y.t],ml:[X.l,Y.m],mr:[X.r,Y.m],bl:[X.l,Y.b],bc:[X.c,Y.b],br:[X.r,Y.b]};
 return m[a]||m.br;
}
function ovAbsPos(o,w,h){
 if(o.anchor==="custom"&&o.x>=0&&o.y>=0)return[o.x,o.y];
 const b=ovBase(o.anchor==="custom"?"br":o.anchor,w,h);
 return[b[0]+(o.dx||0),b[1]+(o.dy||0)];
}
function drawOvMock(box,o,onChange){
 box.innerHTML="";
 const W=box.offsetWidth||320,f=W/1920;
 const el=h("div",{class:"ovdrag"});el.append(ovInner(o));box.append(el);
 const iw=el.offsetWidth||200,ih=el.offsetHeight||100;
 const place=()=>{const p=ovAbsPos(o,iw,ih);el.style.left=(p[0]*f)+"px";el.style.top=(p[1]*f)+"px";el.style.transform="scale("+f+")"};
 place();
 el.addEventListener("pointerdown",e=>{
  e.preventDefault();
  const sx=e.clientX,sy=e.clientY,p0=ovAbsPos(o,iw,ih),dx0=o.dx||0,dy0=o.dy||0;
  const mv=ev=>{
   const ddx=(ev.clientX-sx)/f,ddy=(ev.clientY-sy)/f;
   if(o.anchor==="custom"){o.x=Math.round(Math.max(0,Math.min(1920-iw,p0[0]+ddx)));o.y=Math.round(Math.max(0,Math.min(1080-ih,p0[1]+ddy)))}
   else{o.dx=Math.round(dx0+ddx);o.dy=Math.round(dy0+ddy)}
   place();onChange();
  };
  const up=()=>{window.removeEventListener("pointermove",mv);window.removeEventListener("pointerup",up)};
  window.addEventListener("pointermove",mv);window.addEventListener("pointerup",up);
 });
}

// ---------- заметки (редактор как в Word) ----------
let NOTES={list:[],active:""},ntT=0,ntRange=null,ntBuilt=false,notesReady=false,notesLoadError="",notesLoadRequested=false,ntTextColor="#1c1c1e",ntHighlightColor="#fff2a8";
const newNote=t=>({id:uid(),title:t,html:"",updated:Date.now()});
function normNotes(o){
 const make=(title,html,updated,id,extra={})=>({...extra,id:String(id||uid()),title:String(title||"Заметка"),html:String(html||""),updated:updated||Date.now()});
 const toHtml=v=>{
  if(typeof v==="string")return esc(v).replace(/\r?\n/g,"<br>");
  if(typeof v?.html==="string")return v.html;
  for(const key of ["text","content","body","value"])if(typeof v?.[key]==="string")return esc(v[key]).replace(/\r?\n/g,"<br>");
  return "";
 };
 if(o&&typeof o==="object"&&!Array.isArray(o)){
  if(Array.isArray(o.list)){
   const list=o.list.map((n,i)=>{
    const src=n&&typeof n==="object"?n:{};
    return make(src.title||src.name||("Заметка "+(i+1)),toHtml(n),src.updated,src.id,src);
   });
   if(!list.length)list.push(newNote("Заметка 1"));
   return {...o,list,active:list.some(n=>n.id===o.active)?o.active:list[0].id};
  }
  for(const key of ["notes","documents","items","data"])if(Array.isArray(o[key]))return normNotes({list:o[key],active:o.active||""});
  if(o.note&&typeof o.note==="object")return normNotes(o.note);
 }
 const list=[];
 if(Array.isArray(o)){
  o.forEach((v,i)=>list.push(make(v&&typeof v==="object"?(v.title||v.name):("Заметка "+(i+1)),toHtml(v),v?.updated,v?.id,v&&typeof v==="object"?v:{})));
 }else if(o&&typeof o==="object"){
  Object.keys(o).forEach(k=>{
   const v=o[k];if(v==null||k==="active")return;
   if(typeof v==="string"){if(v.trim())list.push(make(k==="general"?"Общие":k.replace(/^srv:/,"Сервер: "),esc(v).replace(/\r?\n/g,"<br>")));return}
   if(typeof v==="object"){
    const html=toHtml(v);if(html.trim())list.push(make(v.title||(k==="general"?"Общие":k.replace(/^srv:/,"Сервер: ")),html,v.updated,v.id,v));
   }
  });
 }
 if(!list.length)list.push(newNote("Заметка 1"));
 return {list,active:list[0].id};
}
const curNote=()=>NOTES.list.find(n=>n.id===NOTES.active)||NOTES.list[0];
function saveNotes(){if(!notesReady||notesLoadError){toast("Сохранение заблокировано: исходные заметки не удалось безопасно прочитать");return}clearTimeout(ntT);ntT=setTimeout(()=>post("notes-save",JSON.stringify(NOTES)),500)}
function cleanHtml(html){
 try{
  const d=new DOMParser().parseFromString(String(html||""),"text/html"),root=d.body;
  root.querySelectorAll("script,style,iframe,object,embed,link,meta,form,input,button,textarea,select,svg,math,video,audio,source,picture,img,template").forEach(n=>n.remove());
  root.querySelectorAll("*").forEach(n=>{
   Array.from(n.attributes).forEach(a=>{
    const name=a.name.toLowerCase(),value=String(a.value||"").trim();
    if(name.startsWith("on")||["src","srcset","srcdoc","formaction","action","poster","xlink:href"].includes(name)){n.removeAttribute(a.name);return}
    if(name==="href"){
     if(!/^(https?:\/\/|mailto:)/i.test(value))n.removeAttribute(a.name);
     else n.setAttribute("rel","noopener noreferrer");
     return;
    }
    if(name==="style"){
     const src=n.style,safe=document.createElement("span").style;
     const allowed=["font-family","font-size","font-weight","font-style","color","background-color","text-align","text-decoration","line-height","margin-left","margin-right","vertical-align"];
     allowed.forEach(prop=>{
      const v=src.getPropertyValue(prop).trim();if(!v||/url\s*\(|expression|javascript|@import/i.test(v))return;
      let ok=false;
      if(prop==="font-size")ok=/^(?:[6-9]|[1-6]\d)(?:\.\d+)?(?:px|pt|em|rem|%)$/i.test(v);
      else if(prop==="font-weight")ok=/^(normal|bold|[1-9]00)$/i.test(v);
      else if(prop==="font-style")ok=/^(normal|italic|oblique)$/i.test(v);
      else if(prop==="text-align")ok=/^(left|right|center|justify|start|end)$/i.test(v);
      else if(prop==="text-decoration")ok=/^(none|underline|line-through|overline)(\s+(solid|double|dotted|dashed|wavy))?$/i.test(v);
      else if(prop==="line-height")ok=/^(normal|[0-9.]+(?:px|pt|em|rem|%)?)$/i.test(v);
      else if(prop==="margin-left"||prop==="margin-right")ok=/^[0-9.]+(?:px|pt|em|rem)$/i.test(v);
      else if(prop==="vertical-align")ok=/^(baseline|sub|super|top|middle|bottom)$/i.test(v);
      else if(prop==="color"||prop==="background-color")ok=/^(#[0-9a-f]{3,8}|rgba?\([0-9.,%\s]+\)|[a-z]{3,20})$/i.test(v);
      else if(prop==="font-family")ok=/^[\w\s,"'-]{1,100}$/.test(v);
      if(ok)safe.setProperty(prop,v);
     });
     if(safe.cssText)n.setAttribute("style",safe.cssText);else n.removeAttribute("style");
     return;
    }
    if(!["href","rel","style"].includes(name))n.removeAttribute(a.name);
   });
  });
  return root.innerHTML;
 }catch(e){return esc(html||"")}
}
function ntStat(){const t=String($("#paper").innerText||"").trim();$("#nt-stat").textContent="Слов: "+(t?t.split(/\s+/).length:0)+", символов: "+t.length}
let ntPendingFontPx=15;
function ntNormalizeFontTags(){
 const paper=$("#paper");
 $$('font[size="7"]',paper).forEach(f=>{
  const span=document.createElement("span");span.style.fontSize=ntPendingFontPx+"px";
  while(f.firstChild)span.appendChild(f.firstChild);
  f.replaceWith(span);
 });
}
function ntInput(){const n=curNote();if(!n)return;ntNormalizeFontTags();n.html=$("#paper").innerHTML;n.updated=Date.now();saveNotes();ntStat()}
function ntFlush(){const n=curNote();if(n&&ntBuilt)n.html=$("#paper").innerHTML}
function ntRestore(){
 if(!ntRange||typeof getSelection!=="function")return;
 try{const s=getSelection();s.removeAllRanges();s.addRange(ntRange)}catch(e){ntRange=null}
}
function ntExec(c,v){
 $("#paper").focus();ntRestore();
 document.execCommand("styleWithCSS",false,true);
 document.execCommand(c,false,v===undefined?null:v);
 ntInput();
}
function ntFontSize(px){
 const paper=$("#paper"),sel=getSelection();
 if(!sel||!sel.rangeCount||!paper.contains(sel.anchorNode)){toast("Сначала выделите текст");return}
 const range=sel.getRangeAt(0).cloneRange();
 if(range.collapsed){toast("Выделите фрагмент текста для изменения размера");return}
 const size=Math.max(6,Math.min(72,Number(px)||15));
 try{
  const span=document.createElement("span");span.style.fontSize=size+"px";
  const fragment=range.extractContents();span.appendChild(fragment);range.insertNode(span);
  const restored=document.createRange();restored.selectNodeContents(span);
  sel.removeAllRanges();sel.addRange(restored);ntRange=restored.cloneRange();
  ntInput();
 }catch(e){
  // Fallback для сложных выделений через встроенный механизм Chromium.
  ntRestore();document.execCommand("styleWithCSS",false,true);document.execCommand("fontSize",false,"7");
  const root=paper;root.querySelectorAll('font[size="7"]').forEach(f=>{f.removeAttribute("size");f.style.fontSize=size+"px"});
  const now=getSelection();if(now&&now.rangeCount)ntRange=now.getRangeAt(0).cloneRange();ntInput();
 }
}

function buildNtBar(){
 const bar=$("#nt-bar");bar.innerHTML="";
 const btn=(inner,tt,fn)=>h("button",{class:"tb2",type:"button","data-nosound":true,title:tt,onmousedown:e=>{e.preventDefault();fn()}},[inner]);
 const tx=(c,t)=>h("span",{class:"tx "+c,text:t});
 const sep=()=>h("span",{class:"tb-sep"});
 const sel=(opts,onch,w,init)=>{const x=h("select",{class:"in",style:"width:"+w+"px",title:"Выберите формат"},opts.map(o=>h("option",{value:o[0],text:o[1]})));if(init)x.value=init;x.onmousedown=()=>{const q=getSelection();if(q&&q.rangeCount&&$("#paper").contains(q.anchorNode))ntRange=q.getRangeAt(0).cloneRange()};x.onchange=()=>{ntRestore();onch(x.value)};return x};
 const colorTool=(title,cmd,initial,which)=>{
  let current=initial;
  const wrap=h("div",{class:"nt-color-tool",title});
  const apply=h("button",{class:"tb2 nt-color-apply",type:"button",title:"Применить текущий цвет: "+title,onmousedown:e=>{e.preventDefault();ntRestore();ntExec(cmd,current)}},[ic(which==="text"?"edit":"palette",16)]);
  const picker=h("input",{type:"color",class:"nt-color-picker",title:"Выбрать цвет"});picker.value=current;
  const swatch=h("span",{class:"nt-color-swatch"});swatch.style.background=current;
  picker.onmousedown=()=>{const q=getSelection();if(q&&q.rangeCount&&$("#paper").contains(q.anchorNode))ntRange=q.getRangeAt(0).cloneRange()};
  picker.oninput=()=>{current=picker.value;swatch.style.background=current;apply.title="Применить текущий цвет: "+current;if(which==="text")ntTextColor=current;else ntHighlightColor=current;ntRestore();ntExec(cmd,current)};
  wrap.append(apply,swatch,picker);swatch.onclick=()=>picker.click();return wrap;
 };
 bar.append(
  btn(ic("rotate",16),"Отменить (Ctrl+Z)",()=>ntExec("undo")),btn(ic("redo",16),"Повторить (Ctrl+Y)",()=>ntExec("redo")),sep(),
  sel([["Segoe UI","Segoe UI"],["Arial","Arial"],["Calibri","Calibri"],["Times New Roman","Times New Roman"],["Georgia","Georgia"],["Verdana","Verdana"],["Courier New","Courier New"]],v=>ntExec("fontName",v),132,"Segoe UI"),
  sel([10,11,12,13,14,15,16,18,20,24,28,32,36].map(n=>[String(n),String(n)+" px"]),v=>ntFontSize(+v),76,"15"),
  sel([["p","Обычный текст"],["h1","Заголовок 1"],["h2","Заголовок 2"],["h3","Заголовок 3"]],v=>ntExec("formatBlock","<"+v+">"),132,"p"),sep(),
  btn(tx("","B"),"Полужирный (Ctrl+B)",()=>ntExec("bold")),btn(tx("i","I"),"Курсив (Ctrl+I)",()=>ntExec("italic")),
  btn(tx("u","U"),"Подчёркнутый (Ctrl+U)",()=>ntExec("underline")),btn(tx("s","S"),"Зачёркнутый (Ctrl+Shift+X)",()=>ntExec("strikeThrough")),sep(),
  colorTool("Цвет текста","foreColor",ntTextColor,"text"),colorTool("Цвет выделения","hiliteColor",ntHighlightColor,"highlight"),sep(),
  btn(ic("list",16),"Маркированный список (Ctrl+Shift+8)",()=>ntExec("insertUnorderedList")),btn(ic("listol",16),"Нумерованный список (Ctrl+Shift+7)",()=>ntExec("insertOrderedList")),
  btn(ic("outdent",16),"Уменьшить отступ",()=>ntExec("outdent")),btn(ic("indent",16),"Увеличить отступ",()=>ntExec("indent")),sep(),
  btn(ic("alignl",16),"По левому краю",()=>ntExec("justifyLeft")),btn(ic("alignc",16),"По центру",()=>ntExec("justifyCenter")),
  btn(ic("alignr",16),"По правому краю",()=>ntExec("justifyRight")),btn(ic("alignj",16),"По ширине",()=>ntExec("justifyFull")),sep(),
  btn(ic("link",16),"Вставить ссылку",()=>askText("Ссылка","https://",u=>ntExec("createLink",u))),
  btn(ic("minus",16),"Горизонтальная линия",()=>ntExec("insertHorizontalRule")),btn(ic("eraser",16),"Очистить форматирование",()=>ntExec("removeFormat"))
 );
}

function notePlainText(html){
 const root=document.createElement("div");root.innerHTML=cleanHtml(html);
 const walk=n=>{
  if(n.nodeType===3)return n.nodeValue||"";
  if(n.nodeType!==1)return Array.from(n.childNodes||[]).map(walk).join("");
  const tag=n.tagName.toLowerCase();
  if(tag==="br"||tag==="hr")return "\n";
  if(tag==="li")return "• "+Array.from(n.childNodes).map(walk).join("").trim()+"\n";
  const body=Array.from(n.childNodes).map(walk).join("");
  return /^(p|div|h[1-6]|ul|ol|blockquote)$/.test(tag)?body+"\n":body;
 };
 return Array.from(root.childNodes).map(walk).join("").replace(/[ \t]+\n/g,"\n").replace(/\n{3,}/g,"\n\n").trim();
}
function noteHtmlToMarkdown(html){
 const root=document.createElement("div");root.innerHTML=cleanHtml(html);
 const inline=n=>{
  if(n.nodeType===3)return n.nodeValue||"";
  if(n.nodeType!==1)return Array.from(n.childNodes||[]).map(inline).join("");
  const tag=n.tagName.toLowerCase(),v=Array.from(n.childNodes).map(inline).join("");
  if(tag==="br")return "\n";
  if(tag==="strong"||tag==="b")return "**"+v+"**";
  if(tag==="em"||tag==="i")return "*"+v+"*";
  if(tag==="s"||tag==="strike"||tag==="del")return "~~"+v+"~~";
  if(tag==="u")return "<u>"+v+"</u>";
  if(tag==="code")return "`"+v+"`";
  if(tag==="a"&&/^(https?:\/\/|mailto:)/i.test(n.getAttribute("href")||""))return "["+v+"]("+n.getAttribute("href")+")";
  return v;
 };
 const block=n=>{
  if(n.nodeType===3)return n.nodeValue.trim()?inline(n)+"\n\n":"";
  if(n.nodeType!==1)return "";
  const tag=n.tagName.toLowerCase();
  if(tag==="ul"||tag==="ol")return Array.from(n.children).map((li,i)=>(tag==="ol"?(i+1)+".":"-")+" "+inline(li).trim()+"\n").join("")+"\n";
  if(/^h[1-3]$/.test(tag))return "#".repeat(Number(tag[1]))+" "+inline(n).trim()+"\n\n";
  if(tag==="hr")return "---\n\n";
  if(tag==="br")return "\n";
  if(tag==="p"||tag==="div"||tag==="blockquote")return inline(n).trim()+"\n\n";
  return inline(n);
 };
 return Array.from(root.childNodes).map(block).join("").replace(/[ \t]+\n/g,"\n").replace(/\n{3,}/g,"\n\n").trim();
}
function markdownToNoteHtml(markdown){
 const safeInline=s=>String(s).replace(/`([^`]+)`/g,"<code>$1</code>")
  .replace(new RegExp("\\*\\*([^*]+)\\*\\*","g"),"<strong>$1</strong>")
  .replace(/~~([^~]+)~~/g,"<del>$1</del>")
  .replace(new RegExp("\\*([^*]+)\\*","g"),"<em>$1</em>")
  .replace(/\[([^\]]+)\]\((https?:\/\/[^\s)]+|mailto:[^\s)]+)\)/gi,'<a href="$2" rel="noopener noreferrer">$1</a>')
  // Разрешаем только безопасный тег подчёркивания, который использует экспортёр Markdown.
  .replace(/&lt;u&gt;([\s\S]*?)&lt;\/u&gt;/gi,"<u>$1</u>");
 const lines=String(markdown||"").replace(/\r/g,"").split("\n"),out=[];
 let i=0;
 while(i<lines.length){
  const line=lines[i];
  if(!line.trim()){i++;continue}
  const head=/^(#{1,3})\s+(.+)$/.exec(line);
  if(head){const n=head[1].length;out.push("<h"+n+">"+safeInline(esc(head[2]))+"</h"+n+">");i++;continue}
  if(/^\s*(---+|\*\*\*+)\s*$/.test(line)){out.push("<hr>");i++;continue}
  const ul=/^\s*[-*+]\s+/.test(line),ol=/^\s*\d+\.\s+/.test(line);
  if(ul||ol){const tag=ul?"ul":"ol",items=[];
   while(i<lines.length&&(ul?/^\s*[-*+]\s+/:/^\s*\d+\.\s+/).test(lines[i])){
    const val=lines[i].replace(ul?/^\s*[-*+]\s+/:/^\s*\d+\.\s+/,"");items.push("<li>"+safeInline(esc(val))+"</li>");i++;
   }
   out.push("<"+tag+">"+items.join("")+"</"+tag+">");continue;
  }
  const para=[];
  while(i<lines.length&&lines[i].trim()&&!/^(#{1,3})\s+/.test(lines[i])&&!/^\s*(---+|\*\*\*+)\s*$/.test(lines[i])&&!/^\s*[-*+]\s+/.test(lines[i])&&!/^\s*\d+\.\s+/.test(lines[i])){para.push(lines[i]);i++}
  out.push("<p>"+para.map(x=>safeInline(esc(x))).join("<br>")+"</p>");
 }
 return cleanHtml(out.join(""));
}
function encodeUtf8Base64(value){
 const bytes=new TextEncoder().encode(value);let binary="";
 for(let i=0;i<bytes.length;i+=0x8000)binary+=String.fromCharCode(...bytes.subarray(i,i+0x8000));
 return btoa(binary);
}
function exportNotes(scope,ext){
 if(!notesReady||notesLoadError){toast("Заметки ещё не загружены — экспорт пока недоступен");return}
 ntFlush();
 const notes=scope==="all"?NOTES.list.slice():[curNote()].filter(Boolean);
 if(!notes.length){toast("Нет заметок для экспорта");return}
 let content="",baseName="AmazingBinder-notes";
 if(scope==="current")baseName=(notes[0].title||"Заметка");
 if(ext==="txt")content=notes.map(n=>notes.length>1?n.title+"\n"+"=".repeat(Math.min(50,Math.max(3,n.title.length)))+"\n"+notePlainText(n.html):notePlainText(n.html)).join("\n\n");
 else if(ext==="md")content=notes.map(n=>"# "+(n.title||"Без названия")+"\n\n"+noteHtmlToMarkdown(n.html)).join("\n\n---\n\n");
 else{
  const articles=notes.map(n=>"<article><h1>"+esc(n.title||"Без названия")+"</h1>"+cleanHtml(n.html)+"</article>").join("<hr>");
  content='<!doctype html><html lang="ru"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>Amazing Binder — заметки</title><style>body{font:15px/1.65 Segoe UI,Arial,sans-serif;max-width:900px;margin:40px auto;padding:0 24px;color:#222}article{margin:0 0 42px}h1{font-size:26px;border-bottom:1px solid #ddd;padding-bottom:8px}a{color:#185abc}blockquote{border-left:3px solid #aaa;padding-left:14px;color:#555}</style></head><body>'+articles+'</body></html>';
 }
 const safeName=String(baseName).replace(/[<>:"/\\|?*\x00-\x1F]/g,"_").replace(/[. ]+$/g,"").slice(0,90)||"AmazingBinder-notes";
 try{post("notes-export",ext+"\t"+safeName+"."+ext+"\t"+encodeUtf8Base64(content));}
 catch(e){toast("Не удалось подготовить файл: "+e.message)}
}
function importNote(title,html){
 if(!notesReady||notesLoadError){toast("Заметки ещё не загружены — импорт пока недоступен");return}
 title=(title||"Импортированная заметка").trim()||"Импортированная заметка";
 html=cleanHtml(html);
 const duplicate=NOTES.list.find(n=>String(n.title||"").trim().toLocaleLowerCase()===title.toLocaleLowerCase());
 const addCopy=()=>{
  let candidate=title+" (импорт)",i=2;
  while(NOTES.list.some(n=>String(n.title||"").toLocaleLowerCase()===candidate.toLocaleLowerCase())){
   candidate=title+" (импорт "+i+")";i++;
  }
  const n=newNote(candidate);n.html=html;NOTES.list.push(n);NOTES.active=n.id;saveNotes();renderNotes();toast("Заметка импортирована как копия");
 };
 const replaceExisting=()=>{ntFlush();duplicate.html=html;duplicate.updated=Date.now();NOTES.active=duplicate.id;saveNotes();renderNotes();toast("Содержимое заметки заменено")};
 if(duplicate){
  dlg("Заметка уже существует",h("div",{text:"Заметка «"+title+"» уже есть. Импортировать файл как отдельную копию или заменить содержимое существующей заметки?"}),[
   {t:"Отмена"},{t:"Импортировать копию",c:"pri",f:addCopy},{t:"Заменить",c:"dng",f:replaceExisting}
  ],"wide");
 }else{
  const n=newNote(title);n.html=html;NOTES.list.push(n);NOTES.active=n.id;saveNotes();renderNotes();toast("Заметка импортирована");
 }
}
function importNoteContent(fileName,data){
 if(!notesReady||notesLoadError){toast("Заметки ещё не загружены — импорт пока недоступен");return}
 const ext=(String(fileName||"").split(".").pop()||"").toLowerCase();
 if(!["txt","html","htm","md","markdown"].includes(ext)){toast("Поддерживаются только TXT, HTML и Markdown");return}
 let title=String(fileName||"Импортированная заметка").replace(/\.[^.]+$/,"").replace(/[_-]+/g," ").trim(),html="";
 if(ext==="txt")html=esc(data).replace(/\r?\n/g,"<br>");
 else if(ext==="md"||ext==="markdown")html=markdownToNoteHtml(data);
 else{
  const d=new DOMParser().parseFromString(data,"text/html");
  title=(d.title||d.querySelector("h1")?.textContent||title).trim()||title;
  html=cleanHtml(d.body?d.body.innerHTML:data);
 }
 importNote(title,html);
}
async function readNoteFile(file){
 if(!file)return;
 try{importNoteContent(file.name,await file.text())}
 catch(e){toast("Не удалось прочитать файл: "+e.message)}
}

function renderNotes(){
 if(!ntBuilt){buildNtBar();ntBuilt=true}
 const actions=$("#nt-actions");actions.innerHTML="";
 const format=h("select",{class:"in",title:"Формат импорта и экспорта"},[
  h("option",{value:"html",text:"HTML"}),h("option",{value:"md",text:"Markdown"}),h("option",{value:"txt",text:"TXT"})
 ]);
 const actionBtn=(label,cls,title,fn)=>h("button",{class:"btn "+(cls||""),type:"button",title,onclick:fn},[label]);
 actions.append(format,
  actionBtn("Экспорт заметки","","Экспортировать текущую заметку",()=>exportNotes("current",format.value)),
  actionBtn("Экспорт всех","","Экспортировать все заметки",()=>exportNotes("all",format.value)),
  actionBtn("Импорт","pri","Выбрать файл TXT, HTML или Markdown для импорта",()=>post("notes-import"))
 );
 const l=$("#nt-list");l.innerHTML="";
 const paper=$("#paper"),bar=$("#nt-bar");
 if(!notesReady&&!notesLoadError){
  paper.innerHTML="";paper.contentEditable="false";bar.style.pointerEvents="none";bar.style.opacity=".45";
  l.append(h("div",{class:"nt-load-error",style:"color:var(--mut)",text:"Загружаем список документов…"}));
  $("#nt-stat").textContent="Ожидание данных notes.json";
  if(!notesLoadRequested){notesLoadRequested=true;post("notes-reload")}
  return;
 }
 bar.style.pointerEvents=notesLoadError?"none":"auto";bar.style.opacity=notesLoadError?".45":"1";
 if(notesLoadError){
  paper.innerHTML="";paper.contentEditable="false";
  l.append(h("div",{class:"nt-load-error"},[h("b",{text:"Не удалось прочитать заметки"}),h("p",{text:"Исходный файл не перезаписывается. Проверьте notes.json или восстановите резервную копию предыдущей версии."}),actionBtn("Повторить чтение","","Повторить загрузку заметок",()=>{notesLoadRequested=true;post("notes-reload")})]));
  $("#nt-stat").textContent="Загрузка заметок заблокирована для защиты данных";return;
 }
 paper.contentEditable="true";
 NOTES.list.forEach(n=>l.append(h("div",{class:"ntitem"+(n.id===NOTES.active?" on":""),onclick:()=>{ntFlush();NOTES.active=n.id;saveNotes();renderNotes()}},[
  ic("doc",15),h("span",{class:"tn",text:n.title||"Без названия"}),
  h("span",{class:"ib",title:"Переименовать",onclick:e=>{e.stopPropagation();renameNote(n)}},[ic("pencil",13)]),
  h("span",{class:"ib",title:"Удалить",onclick:e=>{e.stopPropagation();delNote(n)}},[ic("trash",13)])])));
 ntPendingFontPx=15;paper.innerHTML=cleanHtml(curNote()?.html||"");ntRange=null;ntStat();
}
function addNote(){if(!notesReady||notesLoadError){toast("Сначала дождитесь загрузки документов");return}ntFlush();const n=newNote("Заметка "+(NOTES.list.length+1));NOTES.list.push(n);NOTES.active=n.id;saveNotes();renderNotes()}
function renameNote(n){askText("Название заметки",n.title,v=>{n.title=v;saveNotes();renderNotes()})}
function delNote(n){
 if(NOTES.list.length<2){toast("Нельзя удалить последнюю заметку");return}
 askConfirm("Удалить заметку «"+n.title+"»?","Удалить",()=>{NOTES.list=NOTES.list.filter(x=>x!==n);if(NOTES.active===n.id)NOTES.active=NOTES.list[0].id;saveNotes();renderNotes()});
}

// ---------- обучение: контент отделён от универсального движка ----------
// РЕДАКТИРОВАНИЕ ОБУЧЕНИЯ ДЛЯ БУДУЩИХ ИЗМЕНЕНИЙ
// -------------------------------------------------------------------------
// Чтобы добавить или переписать обычный шаг, редактируйте только массив
// TUTORIAL_STEPS ниже. Один шаг = один объект со следующими полями:
//   id       — уникальный короткий идентификатор;
//   title    — заголовок карточки;
//   text     — текст объяснения;
//   target   — CSS-селектор подсвечиваемого элемента (или функция);
//   anchor   — элемент, относительно которого ищется свободное место;
//   avoid    — элементы, которые карточка не должна перекрывать;
//   sticker  — номер PNG-стикера от 1 до 12;
//   action   — ключ из TUTORIAL_ACTIONS или null;
//   hint     — необязательная дополнительная заметка.
// Для добавления НОВОГО типа демонстрационного действия добавьте одну функцию
// в TUTORIAL_ACTIONS. Не переписывайте Tutorial Engine, Liquid Engine или
// Adaptive Coach. Все действия выполняются в изолированной временной копии.
// -------------------------------------------------------------------------
const TUTORIAL_STEPS=[
 {id:"welcome",title:"Добро пожаловать в Amazing Binder",text:"Привет! Я проведу небольшую экскурсию по биндеру. Покажу основные возможности, помогу освоить интерфейс и объясню важные правила. Нажимайте «Далее» — я буду сам показывать нужные элементы и выполнять демонстрационные действия.",target:"#tb",anchor:"#tb",position:"center",motion:"intro",sticker:10,action:null,hint:"Все действия во время обучения выполняются на временных примерах. Ваши профили, бинды и заметки останутся нетронутыми."},
 {id:"navigation",title:"Навигация по приложению",text:"Здесь находятся основные разделы: «Отыгровки», «Заметки», «Настройки» и «Журнал». В зависимости от выбранного оформления навигация может быть динамической, верхней или боковой. Я покажу, как открыть меню и переключиться между страницами.",target:()=>S.cfg.navMode==="dynamic"?"#nav-toggle":"#nav",anchor:()=>S.cfg.navMode==="dynamic"?"#nav-toggle":"#nav",position:"bottom-right",motion:"liquid",sticker:4,action:"navigation",hint:"Положение кнопок, их количество и порядок берутся из текущих настроек интерфейса."},
 {id:"profiles",title:"Профили",text:"У каждого профиля свои разделы, отыгровки, переменные, назначения клавиш, звук и параметры оверлея. Можно создать несколько профилей, дать им имена и цвета, а также переименовать или удалить ненужный. Сейчас я покажу полный цикл на временном профиле.",target:"#prof-btn",anchor:"#prof-btn",position:"bottom-right-tall",layout:"tall",motion:"morph",sticker:8,action:"profiles",hint:"Учебный профиль будет создан только в демонстрационной копии и удалится при выходе из обучения."},
 {id:"sections",title:"Разделы и их порядок",text:"Разделы помогают организовать отыгровки. Их можно создавать, переименовывать, удалять и перетаскивать, меняя порядок. Количество разделов не фиксировано — оно зависит от ваших данных.",target:"#tag-add",anchor:"#tag-add",position:"top-center",motion:"liquid",avoid:["#tags"],sticker:1,action:"sections",hint:"В этом примере появится временный раздел «Учебный отдел». Он не попадёт в ваш настоящий профиль."},
 {id:"scripts",title:"Создание отыгровок",text:"Внутри раздела можно хранить сколько угодно отыгровок. У каждой есть название, текст, собственная клавиша и кнопки управления. Я создам пример, чтобы показать, как он появляется в списке и открывается в редакторе.",target:"#sc-add",anchor:"#sc-add",position:"bottom-left",motion:"liquid",sticker:6,action:"scripts",hint:"Для примера используется только вымышленный текст. Никаких сообщений в игровой чат отправлено не будет."},
 {id:"keys",title:"Назначение клавиш",text:"Нажмите на поле «Назначить клавишу», затем выберите удобную клавишу или сочетание. Биндер проверяет конфликты с другими отыгровками и служебными клавишами. Сейчас пример получит клавишу F3.",target:".kb",anchor:".kb",position:"bottom-left",motion:"stay",sticker:4,action:"keys",hint:"Действие запуска будет заблокировано на уровне AHK, поэтому клавиша не отправит текст в игру."},
 {id:"commands",title:"Команды и цвета",text:"Панель команд позволяет быстро вставлять /me, /do, /try, /todo и другие команды. Цвет каждой команды можно настроить отдельно. Нажатие на команду вставляет её в текущую строку редактора.",target:"#cmdbar",anchor:"#cmdbar",position:"bottom-left",motion:"stay",sticker:9,action:"commands",hint:"Можно добавлять собственные команды и задавать им индивидуальные цвета."},
 {id:"delay",title:"Задержки между строками",text:"Тег <time> задаёт паузу между сообщениями. Можно указывать миллисекунды, секунды и минуты, а также применить выбранный интервал ко всем строкам. Для сервера AMAZING ONLINE минимальная задержка — 3 секунды.",target:"#b-time",anchor:"#b-time",position:"bottom-left",motion:"stay",avoid:[".ed","#ta","#pvbox"],sticker:11,action:"delay",hint:"В примере будет вставлен <time 3000мс>. Настоящие настройки задержки не изменятся."},
 {id:"player-id",title:"Переменная {id}",text:"Если в тексте есть {id}, перед запуском появится поле для ввода ID игрока. Введённое значение подставится во все места, где используется эта переменная. Это удобно для документов и взаимодействия с другими игроками.",target:"#b-id",anchor:"#b-id",position:"bottom-left",motion:"stay",sticker:3,action:"playerId",hint:"Здесь мы только вставим переменную в демонстрационный текст, ничего не запуская."},
 {id:"text-vars",title:"Переменные с собственным текстом",text:"Можно использовать переменные вроде {звание}, {должность} или {организация}. Значения сохраняются в настройках профиля, а при запуске их можно подтвердить или изменить. Я покажу добавление переменной в текст.",target:"#b-var",anchor:"#b-var",position:"bottom-left",motion:"stay",sticker:8,action:"variables",hint:"Учебное значение «Сержант» останется только в памяти демонстрационного режима."},
 {id:"editor",title:"Паузы и проверка редактора",text:"Тег <pause> останавливает отыгровку до нажатия клавиши продолжения. Редактор также проверяет формат RP-команд и подсвечивает ошибки и предупреждения. Наведите мышь на подчёркнутый участок, чтобы прочитать пояснение.",target:".ed",anchor:".ed",position:"bottom-left",motion:"stay",avoid:["#ta","#pvbox"],sticker:5,action:"editor",hint:"Ошибочные и корректные примеры можно свободно менять — учебные изменения не сохраняются."},
 {id:"preview",title:"Предпросмотр игрового чата",text:"Здесь видно, как отыгровка будет выглядеть в игровом чате: цвета команд, подставленный ID, задержки и паузы. Предпросмотр обновляется при редактировании текста. Он останется полностью открытым — карточка помощника будет размещена вне области чата.",target:"#pvbox",anchor:"#pvbox",position:"chat-above",motion:"liquid",avoid:["#pvbox","#prev"],sticker:6,action:"preview",hint:"Мы не запускаем отыгровку и не отправляем ничего в игру."},
 {id:"more-features",title:"Заметки, настройки и оверлей",text:"В заметках можно хранить документы и инструкции. В настройках меняются клавиши, звук, оформление, навигация и параметры оверлея биндов. Сам оверлей можно настроить по расположению, размеру, цветам и содержимому. Я по очереди покажу эти разделы. На каждом можно спокойно рассмотреть основные возможности.",target:()=>S.cfg.navMode==="dynamic"?"#nav-toggle":"#nav",anchor:()=>S.cfg.navMode==="dynamic"?"#nav-toggle":"#nav",position:"center",motion:"liquid",autoNext:true,sticker:1,action:"moreFeatures",hint:"Все переключения и изменения выполняются в учебной копии и будут отменены после завершения."},
 {id:"server-rules",title:"Правила RP и сервера",text:"Последний этап — важные ограничения AMAZING ONLINE. Перед использованием биндера ознакомьтесь с правилами оформления команд, задержками и запретами на автоматизацию игровых действий. Правила проекта могут меняться, поэтому проверяйте актуальную редакцию на форуме.",target:"#b-help",anchor:"#b-help",position:"center",motion:"liquid",sticker:10,action:"rules",hint:"После просмотра этого этапа нажмите «Завершить» — и можно пользоваться Amazing Binder."}
];

const RULES=[
 {c:"/me",r:"Действие персонажа: текст с маленькой буквы, в конце точка.",ok:"/me достал паспорт и протянул его.",bad:"/me Достал паспорт и протянул его"},
 {c:"/do",r:"Обстановка и факты: текст с большой буквы, в конце точка (допустимы ? и !).",ok:"/do Паспорт лежит в нагрудном кармане.",bad:"/do паспорт лежит в нагрудном кармане"},
 {c:"/try",r:"Попытка действия, исход определяет сервер. Действие с маленькой буквы.",ok:"/try открыл дверь автомобиля.",bad:"/try Открыл дверь автомобиля"},
 {c:"/todo",r:"Формат Фраза*действие. Звёздочка обязательна, действие после неё с маленькой буквы.",ok:"/todo Держите документы!*сказал он, протягивая папку",bad:"/todo Держите документы!"}
];
const SRV=[
 "Между строками должно проходить не менее 3000 мс (3 секунды). Быстрее нельзя: возможен Деморган за NonRP.",
 "Автоматизация /cuff и /deject запрещена (Warn за сторонний мод). Биндер нужен только для текстовых отыгровок.",
 "Биндеры нельзя использовать для ГРП, ДТП и операций: такие ситуации отыгрываются вручную.",
 "Биндер только вводит текст в чат. Он не должен менять игру, давать преимущество или обходить ограничения сервера.",
 "Правила проекта могут измениться, поэтому сверяйтесь с актуальной версией на форуме AMAZING ONLINE."
];

// Стикеры запрашиваются у AHK по одному: встраивать сотни килобайт Base64 в HTML не нужно.
const TUTORIAL_STICKERS=Object.create(null);
let currentTutorialSticker="";
let tutI=0,tutTab=0,tutBusy=false,tutRequired=false,tutLastAction="";
let TUTORIAL_SANDBOX_ACTIVE=false,TUTORIAL_ALLOW_PERSIST=false,TUTORIAL_SANDBOX=null;
let TUTORIAL_ACTIONS_DONE=new Set();
function tutorialReducedMotionEnabled(){
 return !!(S&&S.cfg&&S.cfg.tutorialReducedMotion) || !!(window.matchMedia&&window.matchMedia("(prefers-reduced-motion: reduce)").matches);
}
// DOM/render waits are never shortened by reduced-motion. Reduced motion changes animation,
// not the amount of time needed for a dialog or a rerender to become available.
const TUTORIAL_PACE={cursor:2050,clickLead:640,clickDown:330,clickSettle:900,betweenActions:850,stepHold:4300,typeChar:86,drag:2200,dom:520,featureHold:15000,liquidGather:980,liquidTravel:1280,liquidSpread:2550,liquidFade:1250,liquidHold:1900,introFill:2850};
const tutWait=ms=>new Promise(resolve=>setTimeout(resolve,Math.max(0,ms|0)));
const tutFrame=()=>new Promise(resolve=>requestAnimationFrame(()=>requestAnimationFrame(resolve)));
const tutClone=o=>JSON.parse(JSON.stringify(o));
function tutorialVisible(el){
 if(!el||!el.isConnected||!el.getClientRects||!el.getClientRects().length)return false;
 const cs=getComputedStyle(el),r=el.getBoundingClientRect();
 const hiddenSource=!!(TUTORIAL_MIRROR_ACTIVE&&el.closest&&el.closest(".tutorial-source-hidden"));
 return cs.display!=="none"&&(cs.visibility!=="hidden"||hiddenSource)&&(Number(cs.opacity||1)>.02||hiddenSource)&&r.width>1&&r.height>1;
}
let TUTORIAL_MIRROR_ACTIVE=false,TUTORIAL_MIRROR_STAGE=null,TUTORIAL_MIRROR_FLOAT=[];
let TUTORIAL_RENDER_MODE="goo",TUTORIAL_RECOVERY_STATE=null,TUTORIAL_BUBBLE_RECT=null,TUTORIAL_EXITING=false;
let TUTORIAL_DIAG_SESSION="";
function tutorialMirrorClone(source){
 const clone=source.cloneNode(true);clone.classList.remove("tutorial-source-hidden");clone.setAttribute("data-tut-mirror-copy","1");
 clone.querySelectorAll(".tutorial-source-hidden").forEach(n=>n.classList.remove("tutorial-source-hidden"));
 clone.style.setProperty("pointer-events","none","important");
 const a=source.querySelectorAll("input,textarea,select"),b=clone.querySelectorAll("input,textarea,select");
 a.forEach((el,i)=>{const copy=b[i];if(!copy)return;try{copy.value=el.value;copy.checked=el.checked;copy.selectedIndex=el.selectedIndex}catch(e){}});
 const sa=source.querySelectorAll("[contenteditable='true']"),sb=clone.querySelectorAll("[contenteditable='true']");sa.forEach((el,i)=>{if(sb[i])sb[i].innerHTML=el.innerHTML});
 return clone;
}
function tutorialMirrorSources(){
 const list=[],app=$("#app");if(app)list.push(app);
 // The app clone already contains profile panels, tooltips and toast; only body-level dialogs need separate copies.
 $$(".mask").filter(el=>!el.hasAttribute("data-tut-mirror-copy")&&!el.closest("#app")&&!el.closest("#tut-exit-confirm")).forEach(el=>list.push(el));
 return list;
}
function tutorialMirrorSync(){
 if(!TUTORIAL_MIRROR_ACTIVE)return;
 const sources=tutorialMirrorSources(),app=sources.find(x=>x.id==="app"),ctxSource=$("#ctxm");
 if(!TUTORIAL_MIRROR_STAGE){TUTORIAL_MIRROR_STAGE=document.createElement("div");TUTORIAL_MIRROR_STAGE.id="tut-demo-stage";document.body.append(TUTORIAL_MIRROR_STAGE)}
 if(app){
  const clone=tutorialMirrorClone(app),cloneCtx=clone.querySelector("#ctxm");
  // Promote the context menu above the cursor while keeping the rest of the preview non-interactive.
  if(cloneCtx)cloneCtx.remove();
  clone.style.setProperty("pointer-events","none","important");clone.style.visibility="visible";clone.style.opacity="1";TUTORIAL_MIRROR_STAGE.replaceChildren(clone);
 }
 TUTORIAL_MIRROR_FLOAT.forEach(n=>n.remove());TUTORIAL_MIRROR_FLOAT=[];
 sources.filter(x=>x!==app).forEach(source=>{const c=tutorialMirrorClone(source);document.body.append(c);TUTORIAL_MIRROR_FLOAT.push(c)});
 if(ctxSource&&ctxSource.classList.contains("on")){
  const c=tutorialMirrorClone(ctxSource),r=ctxSource.getBoundingClientRect(),cs=getComputedStyle(ctxSource);
  c.style.setProperty("position","fixed","important");c.style.setProperty("left",r.left+"px","important");c.style.setProperty("top",r.top+"px","important");
  c.style.setProperty("z-index","66","important");c.style.setProperty("pointer-events","none","important");c.style.setProperty("background-color",cs.backgroundColor,"important");
  c.style.setProperty("border-color",cs.borderTopColor,"important");c.style.setProperty("box-shadow",cs.boxShadow,"important");c.style.setProperty("border-radius",cs.borderRadius,"important");
  document.body.append(c);TUTORIAL_MIRROR_FLOAT.push(c);
 }
 sources.forEach(source=>source.classList.add("tutorial-source-hidden"));
}
function beginTutorialMirror(){
 if(TUTORIAL_MIRROR_ACTIVE)return;
 const sourceApp=$("#app"),coach=$("#tut");
 // The coach is a separate overlay, never part of the hidden/mirrored app.
 ["#tut","#tut-veil","#tut-liquid","#tut-loader","#tut-final-shield","#tut-cursor"].forEach(sel=>{
  const el=$(sel);if(el&&el.parentElement!==document.body)document.body.append(el);
 });
 // The coach keeps the active app palette even after it is moved to document.body.
 if(sourceApp&&coach){
  const cs=getComputedStyle(sourceApp);
  ["--acc","--mut","--line","--card","--txt","--bg","--bg2"].forEach(k=>{
   const v=cs.getPropertyValue(k).trim();if(v)coach.style.setProperty(k,v);
  });
 }
 TUTORIAL_MIRROR_ACTIVE=true;document.body.classList.add("tut-mirror-active");
 if(document.activeElement&&document.activeElement.blur)document.activeElement.blur();
 tutorialMirrorSync();
 if(TUTORIAL_MIRROR_STAGE){TUTORIAL_MIRROR_STAGE.style.opacity="0";TUTORIAL_MIRROR_STAGE.classList.remove("on")}
}
function tutorialCoachTarget(target){return !!(target&&target.closest&&target.closest("#tut,#tut-exit-confirm"))}
["pointerdown","pointerup","click","dblclick","contextmenu","wheel","touchstart"].forEach(type=>{
 window.addEventListener(type,e=>{
  if(!TUTORIAL_MIRROR_ACTIVE||!e.isTrusted||tutorialCoachTarget(e.target))return;
  if(e.cancelable)e.preventDefault();e.stopImmediatePropagation();
 },{capture:true,passive:false});
});
function endTutorialMirror(){
 TUTORIAL_MIRROR_ACTIVE=false;document.body.classList.remove("tut-mirror-active");
 document.querySelectorAll(".tutorial-source-hidden").forEach(n=>n.classList.remove("tutorial-source-hidden"));
 TUTORIAL_MIRROR_FLOAT.forEach(n=>n.remove());TUTORIAL_MIRROR_FLOAT=[];
 if(TUTORIAL_MIRROR_STAGE){TUTORIAL_MIRROR_STAGE.remove();TUTORIAL_MIRROR_STAGE=null}
}
function setTutorialLoader(on,label="Подготовка обучения…"){
 const loader=$("#tut-loader"),text=$("#tut-loader-label");if(!loader)return;
 if(text)text.textContent=label;loader.classList.toggle("on",!!on);
}
function tutorialDiagnostic(error,phase,extra={}){
 const err=error instanceof Error?error:new Error(String(error||"Unknown tutorial error"));
 const stack=String(err.stack||""),line=(stack.match(/(?:\.ahk|<anonymous>|VM\d+)[^\n]*?:(\d+):(\d+)/)||stack.match(/:(\d+):(\d+)(?:\)?(?:\n|$))/)||[]).slice(1);
 const data={session:TUTORIAL_DIAG_SESSION||((TUTORIAL_DIAG_SESSION=uid())&&TUTORIAL_DIAG_SESSION),version:APP_VERSION,phase,step:TUTORIAL_STEPS[tutI]?.id||"unknown",stepIndex:tutI+1,action:tutLastAction||"",message:err.message,stack,sourceLine:line[0]||null,sourceColumn:line[1]||null,viewport:{width:innerWidth,height:innerHeight,dpr:devicePixelRatio},renderMode:TUTORIAL_RENDER_MODE,reducedMotion:tutorialReducedMotionEnabled(),visibility:document.visibilityState,userAgent:navigator.userAgent,extra,attempts:TUTORIAL_RECOVERY_STATE?.attempts||[]};
 try{post("tutorial-diagnostic",JSON.stringify(data))}catch(e){}
 return data;
}
function showTutorialRecovery(error,phase="animation"){
 const box=$("#tut-recovery"),msg=$("#tut-recovery-msg"),card=$("#tut");if(!box)return;
 if(card){card.classList.remove("tut-bubble-shell","tut-interface-pending");card.style.visibility="visible";card.style.opacity="1";card.classList.add("on","tut-interface-ready","content-ready")}
 TUTORIAL_BUBBLE_RECT=null;
 const message=error&&error.message?error.message:String(error||"Неизвестная ошибка");
 const cardRect=card?card.getBoundingClientRect():null;
 TUTORIAL_RECOVERY_STATE={error:message,phase,attempts:[],targetStep:tutI,analysis:{svg:!!$("#tut-liquid"),bodyPath:!!$("#tut-liquid-body"),particleLayer:!!$("#tut-liquid-particles"),cardRect:cardRect?{x:cardRect.x,y:cardRect.y,width:cardRect.width,height:cardRect.height}:null,computedSurface:tutorialSurfaceColor(),renderer:TUTORIAL_RENDER_MODE}};
 tutorialDiagnostic(error,phase,TUTORIAL_RECOVERY_STATE.analysis);
 if(msg)msg.textContent="Анимация столкнулась с ошибкой. Можно повторить с резервным способом или продолжить без эффекта.";
 box.classList.add("on");
}
async function recoverTutorialAnimation(){
 if(!TUTORIAL_RECOVERY_STATE)return;
 const state=TUTORIAL_RECOVERY_STATE,token=++TUTORIAL_RUN_TOKEN,box=$("#tut-recovery"),msg=$("#tut-recovery-msg");tutBusy=true;
 const modes=["solid","fade"];
 for(const mode of modes){
  if(token!==TUTORIAL_RUN_TOKEN)return;
  TUTORIAL_RENDER_MODE=mode;state.attempts.push({mode,status:"started",at:new Date().toISOString()});
  try{
   resetTutorialLiquidOnly();
   const card=$("#tut"),step=TUTORIAL_STEPS[tutI];card.classList.remove("tut-bubble-shell");card.classList.add("tut-interface-pending");card.style.visibility="visible";card.style.opacity="0";
   if(mode==="solid"){
    const r=card.getBoundingClientRect();await animateTutorialRevealFromCenter(r,token,true);
   }else{
    card.style.transition="opacity .65s ease";card.style.opacity="0";await tutWait(80);if(token!==TUTORIAL_RUN_TOKEN)return;
    card.classList.add("on");card.style.opacity="1";await tutWait(720);
   }
   if(token!==TUTORIAL_RUN_TOKEN)return;
   card.classList.remove("tut-interface-pending");card.classList.add("tut-interface-ready","content-ready");card.style.visibility="visible";card.style.opacity="";card.style.transition="";
   state.attempts[state.attempts.length-1].status="success";state.resolvedBy=mode;
   tutorialDiagnostic(new Error("Animation recovered"),"recovery-success",{attempts:state.attempts});
   if(box)box.classList.remove("on");tutBusy=false;TUTORIAL_RECOVERY_STATE=null;return;
  }catch(e){state.attempts[state.attempts.length-1].status="failed: "+String(e);tutorialDiagnostic(e,"recovery-attempt",{mode,attempts:state.attempts})}
 }
 if(msg)msg.textContent="Резервные способы не сработали. Подробный лог сохранён в папке TutorialDiagnostics.";
 tutBusy=false;
}
function skipTutorialAnimation(){
 const card=$("#tut");resetTutorialLiquidOnly();card.style.visibility="visible";card.style.opacity="1";card.classList.remove("tut-interface-pending");card.classList.add("on","content-ready","tut-interface-ready");if($("#tut-recovery"))$("#tut-recovery").classList.remove("on");tutBusy=false;TUTORIAL_RECOVERY_STATE=null;
 tutorialDiagnostic(new Error("User selected continue without animation"),"recovery-skipped");
}
function resetTutorialLiquidOnly(){
 const liquid=$("#tut-liquid"),body=$("#tut-liquid-body"),group=$("#tut-liquid-particles");
 if(liquid){liquid.classList.remove("on");liquid.style.display="none";liquid.style.opacity="1"}
 if(body)body.setAttribute("d","");if(group)group.innerHTML="";
}

async function tutorialWaitFor(check,timeout=1800,interval=55){
 const token=TUTORIAL_RUN_TOKEN,end=Date.now()+timeout;
 while(Date.now()<end){
  if(token!==TUTORIAL_RUN_TOKEN||!TUTORIAL_SANDBOX_ACTIVE)return null;
  try{const v=check();if(v)return v}catch(e){}
  await tutWait(interval);
 }
 if(token!==TUTORIAL_RUN_TOKEN||!TUTORIAL_SANDBOX_ACTIVE)return null;
 try{return check()||null}catch(e){return null}
}
function applyTutorialSticker(name){
 const img=$("#tut-sticker");if(!img)return;
 const src=TUTORIAL_STICKERS[name];if(!src)return;
 img.classList.remove("ready");img.src=src;
 requestAnimationFrame(()=>requestAnimationFrame(()=>img.classList.add("ready")));
}
function setTutorialSticker(n){
 const img=$("#tut-sticker");if(!img)return;
 if(!n){img.classList.remove("ready");return}
 const name=String(n).padStart(2,"0");currentTutorialSticker=name;
 if(TUTORIAL_STICKERS[name])applyTutorialSticker(name);else{img.classList.remove("ready");post("tutorial-sticker",name)}
}
function beginTutorialSandbox(){
 if(TUTORIAL_SANDBOX_ACTIVE)return;
 TUTORIAL_ACTIONS_DONE=new Set();
 clearTimeout(saveT);clearTimeout(ntT);
 // Commit any edits made immediately before the user opened the guide.
 post("save",JSON.stringify(S));
 if(notesReady&&!notesLoadError)post("notes-save",JSON.stringify(NOTES));
 TUTORIAL_SANDBOX={
  S,PROFILES,PCOUNT,NOTES,notesReady,notesLoadError,cur,DRAFT,setTab,bindQuery,navOpen,cap,
  logPg,notesLoadRequested,ntBuilt
 };
 TUTORIAL_SANDBOX_ACTIVE=true;
 // A clean, predictable practice workspace. The user's theme/navigation settings are retained.
 const visibleCfg=(cur==="set"&&DRAFT)?DRAFT:S.cfg;
 const userCfg=tutClone(visibleCfg||{});delete userCfg.vars;
 const d=defaults();
 S={...d,cfg:{...d.cfg,...userCfg},tags:[
  {id:"tut-general",name:"Общее",scripts:[{id:"tut-script-1",name:"Приветствие",key:"F2",text:"/me поправил форму и кивнул.\n<time 3000мс>\n/do Форма опрятная, на груди бейдж."}]},
  {id:"tut-docs",name:"Документы",scripts:[{id:"tut-script-2",name:"Показать удостоверение",key:"",text:"/me достал удостоверение из кармана.\n<time 3000мс>\n/do Удостоверение в раскрытом виде."}]},
  {id:"tut-patrol",name:"Патруль",scripts:[]},
  {id:"tut-other",name:"ЕСС",scripts:[]}
 ],vars:{звание:"Сержант"},sel:{t:"tut-general",s:"tut-script-1"}};
 S.cfg.tutorialStep=userCfg.tutorialStep||0;
 PROFILES={active:"default",list:[{id:"default",name:"Основной",color:"#B8A4FF"}]};PCOUNT={};
 NOTES={list:[{id:"tut-note-1",title:"Памятка для обучения",html:"<p>Это пример заметки. Здесь можно хранить полезную информацию и инструкции.</p>",updated:Date.now()}],active:"tut-note-1"};
 notesReady=true;notesLoadError="";notesLoadRequested=false;ntBuilt=false;
 cur="bind";DRAFT=null;bindQuery="";navOpen=false;cap=null;logPg=0;
 applyAccent(S.cfg.accent);applyUiStyle(S.cfg.uiTheme,S.cfg.uiLayout);applyNav(S.cfg.navMode,S.cfg.navOrder,false);
 renderAll();renderKeys();renderProfBtn();
 $$(".page").forEach(n=>n.classList.toggle("on",n.id==="p-bind"));
 $$(".nav .ni[data-p]").forEach(n=>n.classList.toggle("on",n.dataset.p==="bind"));
}
function endTutorialSandbox(){
 if(!TUTORIAL_SANDBOX_ACTIVE||!TUTORIAL_SANDBOX)return;
 clearTimeout(saveT);clearTimeout(ntT);
 const x=TUTORIAL_SANDBOX;
 S=x.S;PROFILES=x.PROFILES;PCOUNT=x.PCOUNT;NOTES=x.NOTES;notesReady=x.notesReady;notesLoadError=x.notesLoadError;
 cur=x.cur;DRAFT=x.DRAFT;setTab=x.setTab;bindQuery=x.bindQuery;navOpen=x.navOpen;cap=x.cap;logPg=x.logPg;notesLoadRequested=x.notesLoadRequested;ntBuilt=x.ntBuilt;
 TUTORIAL_SANDBOX=null;TUTORIAL_SANDBOX_ACTIVE=false;TUTORIAL_ALLOW_PERSIST=false;TUTORIAL_ACTIONS_DONE=new Set();
 clearSpot();hideTip();$("#profback").classList.remove("on");$("#profbar").classList.remove("open");$("#ctxm").classList.remove("on");$$('.mask').forEach(n=>n.remove());
 $$(".mask.tut-layer").forEach(n=>n.classList.remove("tut-layer"));document.body.classList.remove("sorting");
 const viewCfg=cur==="set"&&DRAFT?DRAFT:S.cfg;
 applyAccent(viewCfg.accent);applyUiStyle(viewCfg.uiTheme,viewCfg.uiLayout);applyNav(viewCfg.navMode,viewCfg.navOrder,navOpen);
 $$(".page").forEach(n=>n.classList.toggle("on",n.id==="p-"+cur));
 $$(".nav .ni[data-p]").forEach(n=>n.classList.toggle("on",n.dataset.p===cur));
 renderAll();renderKeys();renderProfBtn();if(cur==="set")renderSettings();if(cur==="notes")renderNotes();if(cur==="log")renderLog();
}
function persistTutorialProgress(nextStep,completed){
 if(!tutRequired||!TUTORIAL_SANDBOX)return;
 const real=TUTORIAL_SANDBOX.S;
 real.cfg=real.cfg||{};real.cfg.tutorialStep=completed?0:Math.max(0,nextStep);
 if(completed)real.cfg.seen=true;
 TUTORIAL_ALLOW_PERSIST=true;
 try{post("save",JSON.stringify(real))}finally{TUTORIAL_ALLOW_PERSIST=false}
}
function clearSpot(){
 $$(".tut-focus").forEach(n=>n.classList.remove("tut-focus"));
 const v=$("#tut-veil");if(v){v.classList.remove("on");v.style.pointerEvents="none";v.style.display="none"}
}
function resolveTutorialElement(value){
 const selector=typeof value==="function"?value():value;
 if(!selector)return null;
 try{return typeof selector==="string"?$(selector):selector}catch(e){return null}
}
function tutorialTarget(step){return resolveTutorialElement(step&&step.target)}
function tutorialAnchor(step){return resolveTutorialElement(step&&step.anchor)||tutorialTarget(step)}
function tutorialAvoidRects(step){
 const a=[];(step&&step.avoid||[]).forEach(sel=>{const el=resolveTutorialElement(sel);if(tutorialVisible(el))a.push(el.getBoundingClientRect())});return a;
}
function roundRectPath(x,y,w,h,r){r=Math.max(0,Math.min(r,w/2,h/2));return `M${x+r},${y} H${x+w-r} Q${x+w},${y} ${x+w},${y+r} V${y+h-r} Q${x+w},${y+h} ${x+w-r},${y+h} H${x+r} Q${x},${y+h} ${x},${y+h-r} V${y+r} Q${x},${y} ${x+r},${y} Z`}
function updateTutorialSpotlight(el){
 const veil=$("#tut-veil"),path=$("#tut-veil-path");if(!veil||!path)return;
 if(!tutorialVisible(el)){clearSpot();return}
 veil.style.display="block";veil.style.pointerEvents="none";
 $$(".tut-focus").forEach(n=>{if(n!==el)n.classList.remove("tut-focus")});
 const w=Math.max(1,innerWidth),h=Math.max(1,innerHeight);
 veil.setAttribute("viewBox",`0 0 ${w} ${h}`);
 const r=el.getBoundingClientRect(),pad=7,x=Math.max(2,r.left-pad),y=Math.max(2,r.top-pad),rw=Math.min(w-4,r.width+pad*2),rh=Math.min(h-4,r.height+pad*2);
 const outer=`M0 0 H${w} V${h} H0 Z`,hole=roundRectPath(x,y,rw,rh,10);
 path.setAttribute("d",outer+" "+hole);veil.classList.add("on");veil.style.pointerEvents="none";el.classList.add("tut-focus");
}
function rectOverlap(a,b){return a.left<b.right&&a.right>b.left&&a.top<b.bottom&&a.bottom>b.top}
function placeTutorialCard(step,focusEl,keepHidden=false){
 const card=$("#tut");if(!card)return null;
 const layout=step&&step.layout?step.layout:"default";
 if(keepHidden)card.style.transition="none";
 card.dataset.layout=layout;
 card.style.width=layout==="tall"?"min(372px,calc(100vw - 24px))":"min(456px,calc(100vw - 24px))";
 const margin=14;
 const cw=Math.min(Math.max(280,card.offsetWidth||456),innerWidth-margin*2);
 const ch=Math.min(Math.max(130,card.offsetHeight||260),innerHeight-margin*2);
 const anchor=tutorialAnchor(step)||focusEl;
 const a=anchor&&anchor.getBoundingClientRect?anchor.getBoundingClientRect():{left:innerWidth/2,top:innerHeight/2,right:innerWidth/2,bottom:innerHeight/2,width:0,height:0};
 let left=(innerWidth-cw)/2,top=(innerHeight-ch)/2;
 const pos=step&&step.position||"auto";
 const fixedPositions={
  "center":()=>({left:(innerWidth-cw)/2,top:(innerHeight-ch)/2+34}),
  "bottom-right":()=>({left:innerWidth-cw-margin,top:innerHeight-ch-margin}),
  "bottom-right-tall":()=>({left:innerWidth-cw-margin,top:innerHeight-ch-margin}),
  "bottom-left":()=>({left:margin,top:innerHeight-ch-margin}),
  "top-center":()=>({left:(innerWidth-cw)/2,top:margin}),
  "top-left":()=>({left:margin,top:margin}),
  "top-right":()=>({left:innerWidth-cw-margin,top:margin})
 };
 if(fixedPositions[pos]){const q=fixedPositions[pos]();left=q.left;top=q.top}
 else if(pos==="chat-above"){
  const chat=resolveTutorialElement("#pvbox"),r=tutorialVisible(chat)?chat.getBoundingClientRect():a;
  left=r.left+(r.width-cw)/2;top=r.top-ch-16;
  if(top<margin){top=margin;left=innerWidth-cw-margin}
 }
 else{
  const gap=20,candidates=[
   {left:a.right+gap,top:a.top+(a.height-ch)/2},{left:a.left-cw-gap,top:a.top+(a.height-ch)/2},
   {left:a.left+(a.width-cw)/2,top:a.bottom+gap},{left:a.left+(a.width-cw)/2,top:a.top-ch-gap},
   {left:innerWidth-cw-margin,top:margin},{left:margin,top:margin},
   {left:innerWidth-cw-margin,top:innerHeight-ch-margin},{left:margin,top:innerHeight-ch-margin}
  ];
  const avoids=tutorialAvoidRects(step),focusRect=focusEl&&tutorialVisible(focusEl)?focusEl.getBoundingClientRect():null;
  let best=null,bestScore=Infinity;
  candidates.forEach((c,i)=>{
   const x=Math.max(margin,Math.min(innerWidth-cw-margin,c.left)),y=Math.max(margin,Math.min(innerHeight-ch-margin,c.top));
   const b={left:x,top:y,right:x+cw,bottom:y+ch};let score=i*.02;
   if(focusRect&&rectOverlap(b,focusRect))score+=10000000;
   avoids.forEach(v=>{if(rectOverlap(b,v)){const area=Math.max(1,(Math.min(b.right,v.right)-Math.max(b.left,v.left))*(Math.min(b.bottom,v.bottom)-Math.max(b.top,v.top)));score+=area*1000}});
   if(score<bestScore){bestScore=score;best={left:x,top:y}}
  });
  if(best){left=best.left;top=best.top}
 }
 // Preserve the requested corner where possible, but never cover an open editor/dialog.
 const obstacles=tutorialAvoidRects(step);
 if(focusEl&&tutorialVisible(focusEl)&&focusEl!==card)obstacles.push(focusEl.getBoundingClientRect());
 if(obstacles.length&&pos!=="auto"){
  const prefs=[{left,top},{left:innerWidth-cw-margin,top:margin},{left:margin,top:margin},
   {left:margin,top:innerHeight-ch-margin},{left:innerWidth-cw-margin,top:innerHeight-ch-margin},
   {left:(innerWidth-cw)/2,top:margin},{left:(innerWidth-cw)/2,top:innerHeight-ch-margin}];
  let chosen=null,best=Infinity;
  prefs.forEach((q,i)=>{
   const x=Math.max(margin,Math.min(innerWidth-cw-margin,q.left)),y=Math.max(margin,Math.min(innerHeight-ch-margin,q.top));
   const box={left:x,top:y,right:x+cw,bottom:y+ch};let score=i*.025;
   obstacles.forEach(o=>{if(rectOverlap(box,o)){const area=Math.max(1,(Math.min(box.right,o.right)-Math.max(box.left,o.left))*(Math.min(box.bottom,o.bottom)-Math.max(box.top,o.top)));score+=area*1000}});
   if(score<best){best=score;chosen={left:x,top:y}}
  });
  if(chosen){left=chosen.left;top=chosen.top}
 }
 left=Math.max(margin,Math.min(innerWidth-cw-margin,left));top=Math.max(margin,Math.min(innerHeight-ch-margin,top));
 card.style.left=left+"px";card.style.top=top+"px";
 if(!keepHidden){card.classList.remove("prep","liquid-collapse");card.classList.add("on")}
 const rect=card.getBoundingClientRect();
 if(keepHidden)card.dataset.restoreTransition="1";
 return rect;
}
function resetTutorialCursorToSticker(){
 const c=$("#tut-cursor"),st=$("#tut-sticker");if(!c||!st)return;
 // Hide during repositioning so the pointer never teleports from the previous step.
 c.classList.remove("on","down");
 const r=st.getBoundingClientRect();c.style.display="block";c.style.left=(r.left+r.width*.5-3)+"px";c.style.top=(r.top+r.height*.5-3)+"px";c.dataset.placed="1";
}
function hideTutorialCursor(){const c=$("#tut-cursor");if(c){c.classList.remove("on","down");c.style.opacity="0";c.style.display="block"}}
function showTutorialCursorFromPrevious(){const c=$("#tut-cursor");if(c&&c.dataset.placed==="1"){c.style.display="block";c.style.opacity="1";c.classList.add("on")}}
async function moveTutorialCursor(x,y,duration=TUTORIAL_PACE.cursor,runToken=TUTORIAL_RUN_TOKEN){
 const c=$("#tut-cursor");if(!c||runToken!==TUTORIAL_RUN_TOKEN)return false;
 if(c.dataset.placed!=="1")resetTutorialCursorToSticker();
 c.style.display="block";c.classList.add("on");
 const sx=parseFloat(c.style.left)||Math.max(10,innerWidth*.45),sy=parseFloat(c.style.top)||Math.max(10,innerHeight*.45),ex=x-3,ey=y-3;
 duration=tutorialReducedMotionEnabled()?90:Math.max(1,duration);
 const start=performance.now();
 return await new Promise(resolve=>{
  const tick=now=>{
   if(runToken!==TUTORIAL_RUN_TOKEN){resolve(false);return}
   const t=Math.min(1,(now-start)/duration),ease=t<.5?4*t*t*t:1-Math.pow(-2*t+2,3)/2;
   const inertia=Math.sin(t*Math.PI)*1.1;
   c.style.left=(sx+(ex-sx)*ease+inertia)+"px";c.style.top=(sy+(ey-sy)*ease-inertia*.45)+"px";
   if(t<1)requestAnimationFrame(tick);else{c.style.left=ex+"px";c.style.top=ey+"px";resolve(true)}
  };requestAnimationFrame(tick);
 });
}
async function tutorialCursorTo(el,options={}){
 if(!TUTORIAL_SANDBOX_ACTIVE||!tutorialVisible(el))return false;
 const token=TUTORIAL_RUN_TOKEN;
 if(el.scrollIntoView){const r=el.getBoundingClientRect();if(r.top<8||r.bottom>innerHeight-8||r.left<8||r.right>innerWidth-8){try{el.scrollIntoView({block:"nearest",inline:"nearest",behavior:tutorialReducedMotionEnabled()?"auto":"smooth"})}catch(e){}}}
 await tutFrame();if(token!==TUTORIAL_RUN_TOKEN||!tutorialVisible(el))return false;
 const dlg=el.closest&&el.closest(".dlg"),step=TUTORIAL_STEPS[tutI]||{};
 const transient=["#profbar.open","#ctxm.on"].map(sel=>$(sel)).filter(n=>tutorialVisible(n));
 if(dlg){const mask=dlg.closest(".mask");if(mask)mask.classList.add("tut-layer");
  // The coach keeps its authored step position; it never chases transient dialogs.
 }
 const spotlight=options.spotlight&&tutorialVisible(options.spotlight)?options.spotlight:el;
 updateTutorialSpotlight(spotlight);
 const r=el.getBoundingClientRect();
 if(!await moveTutorialCursor(r.left+r.width*.5,r.top+r.height*.5,TUTORIAL_PACE.cursor,token))return false;
 return token===TUTORIAL_RUN_TOKEN&&tutorialVisible(el);
}
async function tutorialClick(el,opts={}){
 const token=TUTORIAL_RUN_TOKEN;
 if(!TUTORIAL_SANDBOX_ACTIVE||!tutorialVisible(el))return false;
 if(!await tutorialCursorTo(el))return false;
 if(token!==TUTORIAL_RUN_TOKEN||!tutorialVisible(el))return false;
 const c=$("#tut-cursor");await tutWait(TUTORIAL_PACE.clickLead);
 if(token!==TUTORIAL_RUN_TOKEN||!tutorialVisible(el))return false;
 if(c)c.classList.add("down");await tutWait(TUTORIAL_PACE.clickDown);
 if(token!==TUTORIAL_RUN_TOKEN||!tutorialVisible(el)){if(c)c.classList.remove("down");return false}
 if(opts.right){
  const r=el.getBoundingClientRect();el.dispatchEvent(new MouseEvent("contextmenu",{bubbles:true,cancelable:true,view:window,clientX:r.left+r.width*.5,clientY:r.top+r.height*.5,button:2,buttons:2}));
 }else el.click();
 tutorialMirrorSync();
 await tutWait(TUTORIAL_PACE.clickSettle);if(c)c.classList.remove("down");
 await tutFrame();if(token!==TUTORIAL_RUN_TOKEN)return false;
 await tutWait(TUTORIAL_PACE.betweenActions);return token===TUTORIAL_RUN_TOKEN;
}
async function tutorialFind(selector,timeout=1800){
 return tutorialWaitFor(()=>{const el=resolveTutorialElement(selector);return tutorialVisible(el)?el:null},timeout,55);
}
async function tutorialTypeText(input,value,delay=TUTORIAL_PACE.typeChar){
 const token=TUTORIAL_RUN_TOKEN;if(!TUTORIAL_SANDBOX_ACTIVE||!tutorialVisible(input))return false;
 if(!await tutorialCursorTo(input))return false;
 if(token!==TUTORIAL_RUN_TOKEN||!tutorialVisible(input))return false;
 input.focus();input.value="";const content=String(value);
 if(tutorialReducedMotionEnabled()){
  input.value=content;input.dispatchEvent(new Event("input",{bubbles:true}));input.dispatchEvent(new Event("change",{bubbles:true}));await tutWait(180);return true;
 }
 for(let i=1;i<=content.length;i++){
  if(token!==TUTORIAL_RUN_TOKEN)return false;
  input.value=content.slice(0,i);input.dispatchEvent(new Event("input",{bubbles:true}));
  if(i%4===0) tutorialMirrorSync();
  if(delay)await tutWait(delay);
 }
 input.dispatchEvent(new Event("change",{bubbles:true}));tutorialMirrorSync();await tutWait(240);return true;
}
async function tutorialDrag(fromEl,toEl){
 const token=TUTORIAL_RUN_TOKEN;if(!TUTORIAL_SANDBOX_ACTIVE||!tutorialVisible(fromEl)||!tutorialVisible(toEl))return false;
 if(!await tutorialCursorTo(fromEl))return false;
 const a=fromEl.getBoundingClientRect(),b=toEl.getBoundingClientRect();
 const sx=a.left+a.width/2,sy=a.top+a.height/2,ex=b.left+b.width/2,ey=b.bottom-4;
 const base={bubbles:true,cancelable:true,button:0,buttons:1,pointerId:7,pointerType:"mouse",isPrimary:true};
 fromEl.dispatchEvent(new PointerEvent("pointerdown",{...base,clientX:sx,clientY:sy}));
 const cursor=$("#tut-cursor");if(cursor)cursor.classList.add("down");
 const duration=tutorialReducedMotionEnabled()?160:TUTORIAL_PACE.drag,start=performance.now();
 await new Promise(resolve=>{
  const tick=now=>{
   if(token!==TUTORIAL_RUN_TOKEN){resolve();return}
   const t=Math.min(1,(now-start)/duration),e=t<.5?4*t*t*t:1-Math.pow(-2*t+2,3)/2,x=sx+(ex-sx)*e,y=sy+(ey-sy)*e;
   if(cursor){cursor.style.left=(x-3)+"px";cursor.style.top=(y-3)+"px"}
   window.dispatchEvent(new PointerEvent("pointermove",{...base,clientX:x,clientY:y}));
   if(t<1)requestAnimationFrame(tick);else resolve();
  };requestAnimationFrame(tick);
 });
 const cancelled=token!==TUTORIAL_RUN_TOKEN;
 // Always release the synthetic pointer so dragSort removes its global listeners.
 window.dispatchEvent(new PointerEvent("pointerup",{...base,clientX:ex,clientY:ey,buttons:0}));
 if(cursor)cursor.classList.remove("down");
 if(!cancelled){tutorialMirrorSync();await tutWait(420)}
 return !cancelled;
}
async function tutorialFillDialog(value,colorIndex=-1){
 const mask=await tutorialWaitFor(()=>$(".mask.on .dlg")?.closest(".mask")||null,1200,45);if(!mask)return false;
 mask.dataset.tutorialLock="1";
 mask.addEventListener("keydown",e=>{if(e.key==="Escape"){e.preventDefault();e.stopImmediatePropagation()}},true);
 $$(".da .btn",mask).filter(b=>!b.classList.contains("pri")).forEach(b=>{b.classList.add("tut-cancel-locked");b.setAttribute("aria-disabled","true")});
 const inp=await tutorialFind(".mask.on .dlg input[type='text']",1600);if(!inp)return false;
 if(!await tutorialTypeText(inp,value))return false;
 if(colorIndex>=0){const sw=$$(".mask.on .swatch")[colorIndex];if(!tutorialVisible(sw)||!await tutorialClick(sw))return false;await tutWait(260)}
 const ok=await tutorialFind(".mask.on .dlg .da .btn.pri",1200);if(!ok||!await tutorialClick(ok))return false;
 return !!(await tutorialWaitFor(()=>!$(".mask.on .dlg"),1800,55));
}
async function tutorialConfirmDialog(){
 const ok=await tutorialFind(".mask.on .da .btn.dng",1400);if(!ok)return false;
 const clicked=await tutorialClick(ok);if(clicked)await tutorialWaitFor(()=>!$(".mask.on .dlg"),1400,50);return clicked;
}
async function tutorialOpenContext(card){
 if(!tutorialVisible(card))return false;
 if(!await tutorialClick(card,{right:true}))return false;
 return !!(await tutorialFind("#ctxm.on",900));
}
async function tutorialOpenProfilePanel(){
 const bar=$("#profbar");if(bar&&bar.classList.contains("open"))return true;
 const button=await tutorialFind("#prof-btn",900);if(!button||!await tutorialClick(button))return false;
 return !!(await tutorialWaitFor(()=>bar&&bar.classList.contains("open")?bar:null,1000,45));
}
function tutorialProfileCard(name){
 return $$("#profgrid .pcard").find(x=>tutorialVisible(x)&&x.querySelector(".pname")?.textContent.trim()===name)||null;
}
async function tutorialRunProfileDemo(){
 if(!await tutorialOpenProfilePanel())return false;
 let add=await tutorialFind("#profgrid .pcard.add",1200);if(!add||!await tutorialClick(add))return false;
 if(!await tutorialFillDialog("Учебный профиль",4))return false;
 const created=await tutorialWaitFor(()=>PROFILES.list.some(p=>p.name==="Учебный профиль")?true:null,1400,55);
 if(!created)return false;
 renderProfBtn();
 // Creating a profile switches to it and deliberately closes the panel. Reopen and reacquire a live card.
 if(!await tutorialOpenProfilePanel())return false;
 let card=await tutorialWaitFor(()=>tutorialProfileCard("Учебный профиль"),1200,55);
 if(!card||!await tutorialOpenContext(card))return false;
 const rename=await tutorialFind("#ctxm div:not(.dng)",1000);if(!rename||!await tutorialClick(rename))return false;
 if(!await tutorialFillDialog("Временный профиль",1))return false;
 const renamed=await tutorialWaitFor(()=>PROFILES.list.some(p=>p.name==="Временный профиль")?true:null,1400,55);
 if(!renamed)return false;
 renderProfBtn();
 // Switch to the original sandbox profile before deleting the temporary one.
 if(!await tutorialOpenProfilePanel())return false;
 const original=tutorialProfileCard("Основной");if(!original||!await tutorialClick(original))return false;
 const switched=await tutorialWaitFor(()=>PROFILES.active==="default"?true:null,1400,55);
 if(!switched)return false;
 if(!await tutorialOpenProfilePanel())return false;
 card=tutorialProfileCard("Временный профиль");if(!card||!await tutorialOpenContext(card))return false;
 const del=await tutorialFind("#ctxm .dng",1000);if(!del||!await tutorialClick(del))return false;
 if(!await tutorialConfirmDialog())return false;
 const deleted=await tutorialWaitFor(()=>!PROFILES.list.some(p=>p.name==="Временный профиль")?true:null,1600,55);
 if(!deleted)return false;
 closeProfbar();renderProfBtn();await tutWait(420);return true;
}
async function tutorialRunSectionDemo(){
 const add=await tutorialFind("#tag-add",1100);if(!add||!await tutorialClick(add))return false;
 if(!await tutorialFillDialog("Учебный отдел"))return false;
 const created=await tutorialWaitFor(()=>S.tags.some(t=>t.name==="Учебный отдел")?true:null,1300,55);
 if(!created)return false;
 // A click on a tag rerenders the entire list. Re-query immediately before dblclick.
 const row=await tutorialFind("#tags .tag:last-child",1000);if(!row||!await tutorialCursorTo(row))return false;
 const token=TUTORIAL_RUN_TOKEN;await tutWait(TUTORIAL_PACE.clickLead);
 if(token!==TUTORIAL_RUN_TOKEN||!tutorialVisible(row))return false;
 row.dispatchEvent(new MouseEvent("dblclick",{bubbles:true,cancelable:true,view:window}));
 if(!await tutorialFillDialog("Учебный отдел — пример"))return false;
 const renamed=await tutorialWaitFor(()=>S.tags.some(t=>t.name==="Учебный отдел — пример")?true:null,1300,55);
 if(!renamed)return false;
 const firstGrip=await tutorialFind("#tags .tag:first-child .grip",900),lastRow=await tutorialFind("#tags .tag:last-child",900);
 if(!firstGrip||!lastRow||!await tutorialDrag(firstGrip,lastRow))return false;
 return true;
}
async function tutorialRunScriptDemo(){
 const add=await tutorialFind("#sc-add",1100);if(!add||!await tutorialClick(add))return false;
 const ready=await tutorialWaitFor(()=>tutorialVisible($("#nm"))&&tutorialVisible($("#ta"))?true:null,1200,55);
 if(!ready)return false;
 const token=TUTORIAL_RUN_TOKEN,nm=$("#nm"),ta=$("#ta");
 if(!await tutorialTypeText(nm,"Демонстрационная отыгровка",TUTORIAL_PACE.typeChar))return false;
 if(token!==TUTORIAL_RUN_TOKEN||!tutorialVisible(ta)||!await tutorialCursorTo(ta))return false;
 ta.value="/me проверил документы и кивнул.\\n<time 3000мс>\\n/do Документы подготовлены.".replace(/\\n/g,"\n");onEdit();
 await tutWait(650);return token===TUTORIAL_RUN_TOKEN;
}
async function tutorialRunKeyDemo(){
 const token=TUTORIAL_RUN_TOKEN;
 const kb=await tutorialFind("#scripts .kb",1100);if(!kb||!await tutorialClick(kb))return false;
 if(token!==TUTORIAL_RUN_TOKEN||!cap)return false;
 await tutWait(520);if(token!==TUTORIAL_RUN_TOKEN)return false;
 const fakeKey=new KeyboardEvent("keydown",{key:"F3",code:"F3",bubbles:true,cancelable:true});Object.defineProperty(fakeKey,"__tutorialSynthetic",{value:true});window.dispatchEvent(fakeKey);
 const assigned=await tutorialWaitFor(()=>!cap?true:null,1100,45);return token===TUTORIAL_RUN_TOKEN&&!!assigned;
}
async function tutorialRunVariableDemo(){
 const b=await tutorialFind("#b-var",1000);if(!b||!await tutorialClick(b))return false;
 return await tutorialFillDialog("звание");
}
async function tutorialEnsureNavOpen(){
 if($("#app").dataset.navMode!=="dynamic"||navOpen)return true;
 const trigger=await tutorialFind("#nav-toggle",1000);if(!trigger||!await tutorialClick(trigger))return false;
 return await tutorialWaitFor(()=>navOpen?true:null,1000,45);
}
async function tutorialFeatureStage(title,description,targetSelector,sticker){
 const token=TUTORIAL_RUN_TOKEN,box=$("#tutbody");
 if(token!==TUTORIAL_RUN_TOKEN)return false;
 const heading=box&&$("h4",box),paragraph=box&&$("p",box);
 if(heading)heading.textContent=title;
 if(paragraph)paragraph.textContent=description;
 setTutorialSticker(sticker);
 const target=await tutorialFind(targetSelector,1400);if(!target)return false;
 updateTutorialSpotlight(target);
 if(!await tutorialCursorTo(target,{spotlight:target}))return false;
 const end=Date.now()+TUTORIAL_PACE.featureHold;
 while(Date.now()<end){if(token!==TUTORIAL_RUN_TOKEN)return false;await tutWait(Math.min(250,end-Date.now()))}
 return token===TUTORIAL_RUN_TOKEN;
}
async function tutorialCountdown(seconds,label="Показ раздела"){
 const token=TUTORIAL_RUN_TOKEN,clock=$("#tut-tour-clock"),end=Date.now()+seconds*1000;
 while(Date.now()<end){if(token!==TUTORIAL_RUN_TOKEN)return false;const left=Math.max(0,Math.ceil((end-Date.now())/1000));if(clock)clock.textContent=label+" · "+left+" с";await tutWait(250)}
 if(clock)clock.textContent="";return token===TUTORIAL_RUN_TOKEN;
}
async function tutorialCardToBubble(){
 const card=$("#tut"),from=card.getBoundingClientRect(),to={left:18,top:innerHeight-66,width:42,height:42};
 card.classList.add("tut-interface-pending");card.classList.remove("tut-interface-ready");
 const ok=await animateTutorialLiquidTo(from,to,TUTORIAL_RUN_TOKEN,{keepBubble:true});
 if(!ok)return false;TUTORIAL_BUBBLE_RECT=to;card.classList.add("tut-bubble-shell");card.style.visibility="hidden";return true;
}
async function tutorialBubbleToCard(title,description,sticker,targetSelector){
 const card=$("#tut"),from=TUTORIAL_BUBBLE_RECT||{left:18,top:innerHeight-66,width:42,height:42};
 const box=$("#tutbody"),head=box&&$("h4",box),para=box&&$("p",box);
 if(head)head.textContent=title;if(para)para.textContent=description;setTutorialSticker(sticker);
 card.classList.remove("tut-bubble-shell");card.style.visibility="hidden";card.classList.add("tut-interface-pending");card.classList.remove("tut-interface-ready");
 const fakeStep={...TUTORIAL_STEPS[tutI],position:"bottom-left",layout:"default",anchor:targetSelector||"#app",avoid:[]};
 const target=resolveTutorialElement(targetSelector);placeTutorialCard(fakeStep,target,true);
 const to=card.getBoundingClientRect();card.style.visibility="visible";card.style.opacity="0";
 const ok=await animateTutorialLiquidTo(from,to,TUTORIAL_RUN_TOKEN,{});if(!ok)return false;
 TUTORIAL_BUBBLE_RECT=null;card.style.visibility="visible";card.style.opacity="";card.classList.remove("tut-interface-pending");card.classList.add("tut-interface-ready","on","content-ready");
 const focus=resolveTutorialElement(targetSelector);if(focus)updateTutorialSpotlight(focus);else clearSpot();
 return true;
}
async function tutorialRunMoreFeatures(){
 const session=TUTORIAL_RUN_TOKEN;
 if(!await tutorialCountdown(15,"Знакомство с дополнительными функциями"))return false;
 if(!await tutorialCardToBubble())return false;
 if(!await tutorialEnsureNavOpen())return false;
 const notes=await tutorialFind("#b-notes",1100);if(!notes||!await tutorialClick(notes))return false;
 if(!await tutorialWaitFor(()=>cur==="notes"?true:null,1400,55))return false;
 if(!await tutorialBubbleToCard("Заметки","Здесь можно хранить памятки, документы и инструкции. Слева находится список документов, а справа — редактор содержимого.",1,"#nt-list"))return false;
 const noteTarget=await tutorialFind("#nt-list",1100);if(noteTarget&&!await tutorialCursorTo(noteTarget,{spotlight:noteTarget}))return false;
 if(!await tutorialCountdown(15,"Заметки"))return false;
 if(!await tutorialCardToBubble())return false;
 if(!await tutorialEnsureNavOpen())return false;
 const settings=await tutorialFind("#b-set",1100);if(!settings||!await tutorialClick(settings))return false;
 if(!await tutorialWaitFor(()=>cur==="set"?true:null,1400,55))return false;
 await tutWait(420);
 let chips=$$("#set-tabs .chip"),look=chips.find(x=>tutorialVisible(x)&&/Оформление/.test(x.textContent));
 if(!look||!await tutorialClick(look))return false;
 if(!await tutorialBubbleToCard("Настройки оформления","Здесь выбираются стиль интерфейса, компоновка, режим навигации, выравнивание кнопок, размер и порядок разделов. Настройки показываются на демонстрационной копии.",9,"#set-body .card"))return false;
 const lookCard=await tutorialFind("#set-body .card",1100);if(lookCard&&!await tutorialCursorTo(lookCard,{spotlight:lookCard}))return false;
 if(!await tutorialCountdown(15,"Настройки оформления"))return false;
 if(!await tutorialCardToBubble())return false;
 chips=$$("#set-tabs .chip");const overlay=chips.find(x=>tutorialVisible(x)&&/Оверлей биндов/.test(x.textContent));
 if(!overlay||!await tutorialClick(overlay))return false;
 if(!await tutorialBubbleToCard("Оверлей биндов","Здесь настраиваются видимость, расположение, размер, цвета и содержимое игрового оверлея. Все параметры можно настроить отдельно от основного окна.",6,"#set-body .card"))return false;
 const overlayCard=await tutorialFind("#set-body .card",1100);if(overlayCard&&!await tutorialCursorTo(overlayCard,{spotlight:overlayCard}))return false;
 if(!await tutorialCountdown(15,"Оверлей биндов"))return false;
 if(!await tutorialCardToBubble())return false;
 if(!await tutorialEnsureNavOpen())return false;
 const bind=await tutorialFind("#b-bind",1100);if(!bind||!await tutorialClick(bind))return false;
 if(!await tutorialWaitFor(()=>cur==="bind"?true:null,1400,55))return false;
 return session===TUTORIAL_RUN_TOKEN;
}

// Действия демонстрации. Добавляя сценарий, используйте готовые помощники выше.
const TUTORIAL_ACTIONS={
 navigation:async()=>{
  const mode=S.cfg.navMode||"dynamic";
  if(mode==="dynamic"&&!await tutorialEnsureNavOpen())return false;
  const notes=await tutorialFind("#b-notes",1100);if(!notes||!await tutorialClick(notes))return false;
  const notesPage=await tutorialWaitFor(()=>cur==="notes"?true:null,1200,55);if(!notesPage)return false;
  if(!await tutorialEnsureNavOpen())return false;
  const bind=await tutorialFind("#b-bind",1100);if(!bind||!await tutorialClick(bind))return false;
  return await tutorialWaitFor(()=>cur==="bind"?true:null,1200,55);
 },
 profiles:tutorialRunProfileDemo,
 sections:tutorialRunSectionDemo,
 scripts:tutorialRunScriptDemo,
 keys:tutorialRunKeyDemo,
 commands:async()=>{const c=await tutorialFind("#cmdbar .cmd:not(.ctl)",1000);if(!c||!await tutorialClick(c))return false;return true},
 delay:async()=>{
  const ta=$("#ta"),before=ta?ta.value:"";
  const b=await tutorialFind("#b-time-ins",1000);if(!ta||!b||!await tutorialClick(b))return false;
  return await tutorialWaitFor(()=>$("#ta")&&$("#ta").value!==before?true:null,1200,55);
 },
 playerId:async()=>{const b=await tutorialFind("#b-id",1000);if(!b||!await tutorialClick(b))return false;return String($("#ta")?.value||"").includes("{id}")},
 variables:tutorialRunVariableDemo,
 editor:async()=>{const b=await tutorialFind("#b-pause",1000);if(!b||!await tutorialClick(b))return false;return String($("#ta")?.value||"").includes("<pause>")},
 preview:async()=>{renderPrev();await tutWait(520);const p=await tutorialFind("#pvbox",1100);if(!p||!await tutorialCursorTo(p,{spotlight:p}))return false;await tutWait(900);return true},
 moreFeatures:tutorialRunMoreFeatures,
 rules:async()=>{go("bind");tutTab=0;await tutWait(520);return cur==="bind"}
};

function appendTutorialRules(box){
 RULES.forEach(r=>box.append(h("div",{class:"rc"},[h("b",{text:r.c}),h("p",{text:r.r}),h("div",{class:"ok",text:"Правильно: "+r.ok}),h("div",{class:"bad",text:"Неправильно: "+r.bad})])));
 box.append(h("div",{class:"rc"},[h("b",{text:"Правила AMAZING ONLINE при использовании биндера"}),h("ul",{class:"srv"},SRV.map(x=>h("li",{text:x})))]));
}
function renderTutorialRules(){
 const box=$("#tutbody");box.innerHTML="";appendTutorialRules(box);
 box.append(h("div",{class:"gnav"},[h("span",{class:"gnav-spacer",text:"Вернитесь к шагам, чтобы завершить экскурсию."}),h("div",{class:"btn pri",text:"К шагам",onclick:()=>{tutTab=0;renderTut(false)}})]));
}
function renderTutorialStepContent(step){
 const box=$("#tutbody");box.innerHTML="";
 const page=h("div",{class:"gs"},[
  h("div",{class:"gn",text:"ШАГ "+(tutI+1)+" ИЗ "+TUTORIAL_STEPS.length}),
  h("h4",{text:step.title}),h("p",{text:fillK(step.text)}),
  step.hint?h("div",{class:"gextra",text:fillK(step.hint)}):null
 ]);
 box.append(page);
 if(step.id==="server-rules")appendTutorialRules(box);
 const nav=step.id==="more-features"
  ?h("div",{class:"gnav"},[h("span",{class:"gnav-spacer",text:"Автоматическая экскурсия · переход к правилам без кнопки"}),h("span",{class:"tut-tour-clock",id:"tut-tour-clock",text:"15 с"})])
  :h("div",{class:"gnav"},[
    h("span",{class:"gnav-spacer",text:tutRequired?"Первое знакомство":"Повторное обучение"}),
    h("span",{class:"tut-tour-clock",id:"tut-tour-clock",text:""}),
    h("div",{class:"btn",text:"Назад",onclick:()=>{if(!tutBusy&&tutI>0)transitionTutorialTo(tutI-1)}}),
    h("div",{class:"btn pri",text:tutI===TUTORIAL_STEPS.length-1?"Завершить":"Далее",onclick:()=>{if(tutI===TUTORIAL_STEPS.length-1){completeTutorial();return}if(!tutBusy)transitionTutorialTo(tutI+1)}})
  ]);
 box.append(nav);
}
async function runTutorialStepAction(step){
 if(!step||!step.action||!TUTORIAL_SANDBOX_ACTIVE)return;
 const action=TUTORIAL_ACTIONS[step.action];if(typeof action!=="function")return;
 const token=TUTORIAL_RUN_TOKEN;
 // Revisiting a completed step only re-focuses its target; it never duplicates demo data.
 if(TUTORIAL_ACTIONS_DONE.has(step.id)){const target=tutorialTarget(step);if(tutorialVisible(target))await tutorialCursorTo(target);return}
 tutLastAction=step.id;
 try{
  const ok=await action(step);
  tutorialMirrorSync();
  if(token===TUTORIAL_RUN_TOKEN&&ok===true)TUTORIAL_ACTIONS_DONE.add(step.id);
  else if(token===TUTORIAL_RUN_TOKEN)toast("Не удалось полностью показать этот шаг. Попробуйте ещё раз или перейдите дальше.");
  return ok===true;
 }catch(e){try{post("jserr","tutorial action "+step.id+": "+String(e));toast("Ошибка демонстрации шага. Попробуйте ещё раз.")}catch(x){}return false}
}
async function renderTut(runAction=true){
 $$(".tut .tab").forEach((t,i)=>t.classList.toggle("on",i===tutTab));
 const close=$("#tut-x");if(close)close.style.display="grid";
 if(tutTab===1){renderTutorialRules();setTutorialSticker(10);const focus=$("#b-help");if(focus)updateTutorialSpotlight(focus);else clearSpot();return}
 const step=TUTORIAL_STEPS[tutI];if(!step)return;
 renderTutorialStepContent(step);setTutorialSticker(step.sticker);
 const card=$("#tut");card.classList.add("on","content-ready");card.classList.remove("content-pending");
 const initial=tutorialTarget(step);if(initial&&initial.scrollIntoView){try{initial.scrollIntoView({block:"nearest",inline:"nearest",behavior:tutorialReducedMotionEnabled()?"auto":"smooth"})}catch(e){}}
 await tutFrame();
 if(initial)updateTutorialSpotlight(initial);else clearSpot();
 if(!card.style.left||!card.style.top)placeTutorialCard(step,initial);
 if(runAction){
  const token=TUTORIAL_RUN_TOKEN;tutBusy=true;
  try{await runTutorialStepAction(step);if(token===TUTORIAL_RUN_TOKEN)await tutWait(TUTORIAL_PACE.stepHold)}
  finally{if(token===TUTORIAL_RUN_TOKEN)tutBusy=false}
  if(token===TUTORIAL_RUN_TOKEN&&step.autoNext&&TUTORIAL_ACTIONS_DONE.has(step.id)&&tutI<TUTORIAL_STEPS.length-1){await tutWait(700);if(token===TUTORIAL_RUN_TOKEN&&!tutBusy)transitionTutorialTo(tutI+1)}
 }
}
let TUTORIAL_RUN_TOKEN=0;
function resetTutorialVisuals(){
 const card=$("#tut"),liquid=$("#tut-liquid"),cursor=$("#tut-cursor"),veil=$("#tut-veil"),group=$("#tut-liquid-particles");
 if(card){card.classList.remove("on","prep","liquid-collapse","content-pending","content-ready","tut-interface-pending","tut-interface-ready","tut-bubble-shell");card.style.left="";card.style.top="";card.style.opacity="";card.style.visibility="";card.style.transform="";card.style.width="";card.style.transition="";card.dataset.layout="default";delete card.dataset.restoreTransition}
 if(liquid){liquid.classList.remove("on");liquid.style.cssText="display:none;pointer-events:none";liquid.setAttribute("viewBox",`0 0 ${innerWidth} ${innerHeight}`)}
 if(group){group.innerHTML="";group.style.fill="";group.style.filter=""}
 const bodyPath=$("#tut-liquid-body");if(bodyPath)bodyPath.setAttribute("d","");
 setTutorialLoader(false);const finalShield=$("#tut-final-shield");if(finalShield)finalShield.style.display="none";
 const exitConfirm=$("#tut-exit-confirm");if(exitConfirm)exitConfirm.remove();
 document.body.classList.remove("sorting","tut-running","tut-mirror-active");TUTORIAL_BUBBLE_RECT=null;TUTORIAL_EXITING=false;
 if(cursor){cursor.classList.remove("on","down");cursor.style.left="";cursor.style.top="";cursor.style.display="none";delete cursor.dataset.placed}
 if(veil){veil.classList.remove("on");veil.style.pointerEvents="none";veil.style.display="none"}
 $$(".mask.tut-layer").forEach(n=>n.classList.remove("tut-layer"));clearSpot();hideTip();
 const app=$("#app"); if(app){app.style.pointerEvents="";app.removeAttribute("inert");app.style.opacity="";app.style.visibility="";app.style.transition=""}
}
function createTutorialParticleGroup(){
 const group=$("#tut-liquid-particles");if(!group)return [];
 group.innerHTML="";const ns="http://www.w3.org/2000/svg",out=[];
 for(let i=0;i<240;i++){const c=document.createElementNS(ns,"circle");c.setAttribute("r","5.6");group.append(c);out.push(c)}
 return out;
}
function setTutorialParticle(p,x,y,r){p.setAttribute("cx",x.toFixed(2));p.setAttribute("cy",y.toFixed(2));p.setAttribute("r",Math.max(.1,r).toFixed(2))}
function smoothInOut(t){return t<.5?4*t*t*t:1-Math.pow(-2*t+2,3)/2}
function clamp01(v){return Math.max(0,Math.min(1,v))}
function seededNoise(i,salt=0){const v=Math.sin((i+1)*127.1+(salt+1)*311.7)*43758.5453;return v-Math.floor(v)}
function liquidRectPoints(rect,count=80){
 const cx=rect.left+rect.width/2,cy=rect.top+rect.height/2,rx=Math.max(2,rect.width/2),ry=Math.max(2,rect.height/2),out=[],power=.56;
 for(let i=0;i<count;i++){const a=-Math.PI/2+i/count*Math.PI*2,ca=Math.cos(a),sa=Math.sin(a);out.push({x:cx+rx*Math.sign(ca)*Math.pow(Math.abs(ca),power),y:cy+ry*Math.sign(sa)*Math.pow(Math.abs(sa),power)})}
 return out;
}
function liquidStarPoints(cx,cy,radius,count=80,rotation=-Math.PI/2){
 const out=[];for(let i=0;i<count;i++){const a=rotation+i/count*Math.PI*2,rad=radius*(.68+.32*((Math.cos(a*5)+1)/2));out.push({x:cx+Math.cos(a)*rad,y:cy+Math.sin(a)*rad})}return out;
}
function liquidBlobPoints(cx,cy,rx=22,ry=19,count=80){
 const out=[];for(let i=0;i<count;i++){const a=-Math.PI/2+i/count*Math.PI*2,rad=1+.075*Math.sin(3*a+.4)+.035*Math.sin(5*a+1.1);out.push({x:cx+Math.cos(a)*rx*rad,y:cy+Math.sin(a)*ry*rad})}return out;
}
function liquidPath(points){return points.map((p,i)=>(i?"L":"M")+p.x.toFixed(2)+" "+p.y.toFixed(2)).join(" ")+" Z"}
function mixLiquidPoints(a,b,t){return a.map((p,i)=>({x:p.x+(b[i].x-p.x)*t,y:p.y+(b[i].y-p.y)*t}))}
function liquidParticleGrid(rect,count=240){
 const cols=24,rows=10,out=[];for(let i=0;i<count;i++){const c=i%cols,r=Math.floor(i/cols),u=c/(cols-1),v=r/(rows-1);out.push({x:rect.left+5+u*Math.max(1,rect.width-10),y:rect.top+5+v*Math.max(1,rect.height-10)})}return out;
}
function liquidParticleBlob(cx,cy,count=240){const out=[];for(let i=0;i<count;i++){const a=seededNoise(i,17)*Math.PI*2,rad=Math.sqrt(seededNoise(i,18));out.push({x:cx+Math.cos(a)*rad*20,y:cy+Math.sin(a)*rad*17})}return out}
async function liquidAnimate(duration,fn,token=TUTORIAL_RUN_TOKEN){
 return new Promise(resolve=>{let start=0,last=0;const tick=now=>{if(token!==TUTORIAL_RUN_TOKEN){resolve(false);return}if(!start){start=now;last=now}const dt=Math.min(.034,Math.max(.001,(now-last)/1000));last=now;const t=clamp01((now-start)/duration);fn(t,dt);if(t<1)requestAnimationFrame(tick);else resolve(true)};requestAnimationFrame(tick)});
}
function tutorialSurfaceColor(){
 const card=$("#tut"),value=card?getComputedStyle(card).backgroundColor:"";
 return value&&value!=="rgba(0, 0, 0, 0)"?value:"rgb(22, 28, 33)";
}
function setupTutorialLiquid(color=null){
 const svg=$("#tut-liquid"),body=$("#tut-liquid-body"),group=$("#tut-liquid-particles");if(!svg||!body||!group)return null;
 const exact=color||tutorialSurfaceColor();
 svg.setAttribute("viewBox",`0 0 ${innerWidth} ${innerHeight}`);svg.style.display="block";svg.style.opacity="1";svg.classList.add("on");
 body.style.fill=exact;body.style.filter="none";group.style.fill=exact;
 // The broad surface stays crisp and color-exact. Only tiny satellite drops are merged.
 group.style.filter=TUTORIAL_RENDER_MODE==="goo"?"url(#tut-liquid-goo)":"none";
 return {svg,body,group,color:exact};
}
async function animateTutorialLiquidTo(fromRect,destRect,token=TUTORIAL_RUN_TOKEN,opts={}){
 if(!fromRect||!destRect)return false;
 const card=$("#tut"),parts=setupTutorialLiquid(tutorialSurfaceColor());if(!parts)return false;
 const {svg,body,group}=parts;
 const fromCenter={x:fromRect.left+fromRect.width/2,y:fromRect.top+fromRect.height/2};
 const toCenter={x:destRect.left+destRect.width/2,y:destRect.top+destRect.height/2};
 const isBubble=!!opts.sourceBubble||!!TUTORIAL_BUBBLE_RECT;
 const startShape=isBubble?liquidBlobPoints(fromCenter.x,fromCenter.y,21,18):liquidRectPoints(fromRect);
 const startParticles=isBubble?liquidParticleBlob(fromCenter.x,fromCenter.y):liquidParticleGrid(fromRect);
 const blob=liquidBlobPoints(fromCenter.x,fromCenter.y,25,21);
 const blobParticles=liquidParticleBlob(fromCenter.x,fromCenter.y);
 const particles=createTutorialParticleGroup();
 body.setAttribute("d",liquidPath(startShape));
 particles.forEach((p,i)=>{const q=startParticles[i]||fromCenter;setTutorialParticle(p,q.x,q.y,3.8+seededNoise(i,10)*1.0)});
 card.classList.add("tut-interface-pending");card.classList.remove("tut-interface-ready");card.style.visibility="visible";
 card.style.opacity="0";
 // Phase 1: the complete card surface gathers into one visible, connected drop.
 const gather=await liquidAnimate(TUTORIAL_PACE.liquidGather,(t)=>{
  const e=smoothInOut(t),shape=mixLiquidPoints(startShape,blob,e);body.setAttribute("d",liquidPath(shape));
  particles.forEach((p,i)=>{
   const a=startParticles[i]||fromCenter,b=blobParticles[i];
   const lag=clamp01((t-seededNoise(i,31)*.075)/.925),q=smoothInOut(lag);
   const wob=Math.sin(t*8+i*.29)*1.35*(1-q);
   setTutorialParticle(p,a.x+(b.x-a.x)*q+wob,a.y+(b.y-a.y)*q-wob*.38,3.9+seededNoise(i,32)*.65);
  });
 },token);
 if(!gather)return false;
 // Phase 2: preserve the mass and its volume in flight. A damped spring follows a
 // smooth bezier path; stretch stays restrained and reaches zero at the destination.
 let x=fromCenter.x,y=fromCenter.y,vx=0,vy=0;
 const dx=toCenter.x-fromCenter.x,dy=toCenter.y-fromCenter.y;
 const cp1={x:fromCenter.x+dx*.28-dy*.07,y:fromCenter.y+dy*.28+dx*.07};
 const cp2={x:fromCenter.x+dx*.72+dy*.07,y:fromCenter.y+dy*.72-dx*.07};
 const bez=(t,a,b,c,d)=>Math.pow(1-t,3)*a+3*Math.pow(1-t,2)*t*b+3*(1-t)*t*t*c+t*t*t*d;
 const travelMs=Math.min(1750,Math.max(1080,TUTORIAL_PACE.liquidTravel+Math.hypot(dx,dy)*.20));
 const travel=await liquidAnimate(travelMs,(t,dt)=>{
  const q=smoothInOut(t),tx=bez(q,fromCenter.x,cp1.x,cp2.x,toCenter.x),ty=bez(q,fromCenter.y,cp1.y,cp2.y,toCenter.y);
  const stiffness=46,damping=Math.exp(-10*dt);
  vx+=(tx-x)*stiffness*dt;vy+=(ty-y)*stiffness*dt;vx*=damping;vy*=damping;x+=vx*dt;y+=vy*dt;
  if(t>.94){const snap=smoothInOut((t-.94)/.06);x+=(toCenter.x-x)*snap;y+=(toCenter.y-y)*snap}
  const speed=Math.hypot(vx,vy),angle=Math.atan2(vy,vx),stretch=Math.min(.13,speed*.00034)*(1-smoothInOut(Math.max(0,(t-.82)/.18))),rot=angle*.08;
  const moving=blob.map(p=>{const ax=p.x-fromCenter.x,ay=p.y-fromCenter.y,xx=ax*(1+stretch),yy=ay*(1-stretch*.24);return{x:x+xx*Math.cos(rot)-yy*Math.sin(rot),y:y+xx*Math.sin(rot)+yy*Math.cos(rot)}});
  body.setAttribute("d",liquidPath(moving));
  particles.forEach((p,i)=>{
   const b=blobParticles[i],ax=b.x-fromCenter.x,ay=b.y-fromCenter.y;
   const wig=Math.sin(t*6+i*.31)*.42*(1-t);
   const px=x+ax*(1+stretch)+wig,py=y+ay*(1-stretch*.2)-wig*.35;
   setTutorialParticle(p,px,py,3.8+seededNoise(i,32)*.65);
  });
 },token);
 if(!travel)return false;
 // Phase 3: expand the same connected body to the exact destination rectangle.
 // The path itself covers every pixel: particle spacing can never create holes.
 const destShape=liquidRectPoints(destRect),destParticles=liquidParticleGrid(destRect);
 const endBlob=liquidBlobPoints(toCenter.x,toCenter.y,25,21);
 const arrive=await liquidAnimate(TUTORIAL_PACE.liquidSpread,t=>{
  const e=smoothInOut(t),shape=mixLiquidPoints(endBlob,destShape,e);body.setAttribute("d",liquidPath(shape));
  particles.forEach((p,i)=>{
   const a=blobParticles[i],b=destParticles[i],lag=clamp01((t-seededNoise(i,49)*.03)/.97),q=smoothInOut(lag);
   setTutorialParticle(p,toCenter.x+(a.x-fromCenter.x)+(b.x-a.x)*q,toCenter.y+(a.y-fromCenter.y)+(b.y-a.y)*q,3.8+seededNoise(i,50)*.5);
  });
 },token);
 if(!arrive)return false;
 // The fluid fully occupies the future card for a moment. The card sits beneath it
 // with controls/text hidden; after the hold the liquid fades away and content wakes up.
 await tutWait(TUTORIAL_PACE.liquidHold);if(token!==TUTORIAL_RUN_TOKEN)return false;
 if(opts.keepBubble){
  const bubble=liquidBlobPoints(toCenter.x,toCenter.y,21,18);
  body.setAttribute("d",liquidPath(bubble));group.innerHTML="";svg.style.opacity="1";
  TUTORIAL_BUBBLE_RECT={left:toCenter.x-21,top:toCenter.y-18,width:42,height:36};
  card.style.visibility="hidden";card.style.opacity="0";return true;
 }
 card.style.opacity="1";
 const fade=await liquidAnimate(TUTORIAL_PACE.liquidFade,t=>{svg.style.opacity=String(1-t)},token);
 if(!fade)return false;
 svg.classList.remove("on");svg.style.display="none";svg.style.opacity="1";group.innerHTML="";body.setAttribute("d","");
 card.style.opacity="";card.style.visibility="visible";TUTORIAL_BUBBLE_RECT=null;
 return true;
}

async function animateTutorialRevealFromCenter(rect,token,solid=false){
 const center={x:innerWidth/2,y:innerHeight/2},star=liquidStarPoints(center.x,center.y,30),target=liquidRectPoints(rect),parts=setupTutorialLiquid(tutorialSurfaceColor());if(!parts)return false;
 const {svg,body,group}=parts;
 body.setAttribute("d",liquidPath(star));
 const dots=solid?[]:createTutorialParticleGroup(),startDots=liquidParticleBlob(center.x,center.y),endDots=liquidParticleGrid(rect);
 dots.forEach((p,i)=>{const q=startDots[i];setTutorialParticle(p,q.x,q.y,3.8+seededNoise(i,61)*.6)});
 const stage=$("#tut-demo-stage");if(stage){stage.style.opacity="0";stage.classList.add("on")}
 // The star starts far away, flies toward the viewer and rotates before becoming fluid.
 const approach=await liquidAnimate(1320,t=>{
  const e=1-Math.pow(1-t,3),scale=.22+.88*e,rot=-Math.PI*.85+Math.PI*3.1*e;
  const pts=star.map(p=>{const dx=p.x-center.x,dy=p.y-center.y;return{x:center.x+dx*scale*Math.cos(rot)-dy*scale*Math.sin(rot),y:center.y+dx*scale*Math.sin(rot)+dy*scale*Math.cos(rot)}});
  body.setAttribute("d",liquidPath(pts));
 },token);
 if(!approach)return false;
 if(stage)stage.style.opacity="1";
 // Liquid spreads from the star and continuously fills the full card silhouette.
 const spread=await liquidAnimate(TUTORIAL_PACE.introFill,t=>{
  const e=smoothInOut(t);body.setAttribute("d",liquidPath(mixLiquidPoints(star,target,e)));
  dots.forEach((p,i)=>{const a=startDots[i],b=endDots[i],q=smoothInOut(clamp01((t-seededNoise(i,27)*.025)/.975));setTutorialParticle(p,a.x+(b.x-a.x)*q,a.y+(b.y-a.y)*q,3.8+seededNoise(i,62)*.55)});
 },token);
 if(!spread)return false;
 await tutWait(2100);if(token!==TUTORIAL_RUN_TOKEN)return false;
 const fade=await liquidAnimate(TUTORIAL_PACE.liquidFade,t=>{svg.style.opacity=String(1-t)},token);if(!fade)return false;
 svg.classList.remove("on");svg.style.display="none";svg.style.opacity="1";group.innerHTML="";body.setAttribute("d","");
 if(stage){stage.style.opacity="1";stage.classList.add("on")}
 return true;
}

async function playTutorialIntro(token){
 const card=$("#tut"),step=TUTORIAL_STEPS[tutI];if(!card||!step)return false;
 renderTutorialStepContent(step);setTutorialSticker(step.sticker);card.classList.add("prep","tut-interface-pending");card.classList.remove("on","content-ready","tut-interface-ready");
 card.style.visibility="visible";card.style.opacity="0";placeTutorialCard(step,tutorialTarget(step),true);
 const rect=card.getBoundingClientRect();setTutorialLoader(true,"Подготовка обучения…");await tutWait(620);if(token!==TUTORIAL_RUN_TOKEN)return false;setTutorialLoader(false);
 const stage=$("#tut-demo-stage");if(stage){stage.style.opacity="0";stage.classList.add("on")}
 const ok=await animateTutorialRevealFromCenter(rect,token,false);if(!ok)return false;
 card.classList.remove("prep","tut-interface-pending");card.classList.add("on","content-ready","tut-interface-ready");card.style.opacity="";card.style.visibility="visible";await tutFrame();
 const target=tutorialTarget(step);if(target)updateTutorialSpotlight(target);else clearSpot();
 if($("#tut-recovery"))$("#tut-recovery").classList.remove("on");
 return token===TUTORIAL_RUN_TOKEN;
}
function openTutorial(tab){
 if(TUTORIAL_EXITING)return;
 post("tutorial-session-start");
 if(!TUTORIAL_SANDBOX_ACTIVE)beginTutorialSandbox();
 TUTORIAL_RUN_TOKEN++;const token=TUTORIAL_RUN_TOKEN;tutRequired=!GLOBAL_ONBOARDING_COMPLETED;
 tutTab=tab||0;tutI=tutRequired?Math.max(0,Math.min(TUTORIAL_STEPS.length-1,Number(TUTORIAL_SANDBOX.S.cfg.tutorialStep)||0)):0;
 tutBusy=false;tutLastAction="";TUTORIAL_BUBBLE_RECT=null;TUTORIAL_RENDER_MODE="goo";TUTORIAL_RECOVERY_STATE=null;resetTutorialVisuals();
 beginTutorialMirror();const card=$("#tut");card.classList.add("on","tut-interface-pending");card.style.visibility="visible";card.style.opacity="0";
 const stage=$("#tut-demo-stage");if(stage){stage.style.opacity="0";stage.classList.remove("on")}
 document.body.classList.add("tut-running");
 if(tutI===0&&tutTab===0){playTutorialIntro(token).then(ok=>{if(!ok&&token===TUTORIAL_RUN_TOKEN){showTutorialRecovery(new Error("Не удалось воспроизвести стартовое заполнение карточки"),"intro");return}if(ok&&token===TUTORIAL_RUN_TOKEN){const step=TUTORIAL_STEPS[tutI],target=tutorialTarget(step);if(target)updateTutorialSpotlight(target);tutBusy=true;runTutorialStepAction(step).finally(()=>{if(token===TUTORIAL_RUN_TOKEN){tutBusy=false;if(step.autoNext&&TUTORIAL_ACTIONS_DONE.has(step.id))transitionTutorialTo(tutI+1)}})}}).catch(e=>showTutorialRecovery(e,"intro"))}
 else {card.style.opacity="1";card.style.visibility="visible";card.classList.remove("tut-interface-pending");card.classList.add("tut-interface-ready");renderTut(true)}
}
function showForcedTutorialExitDialog(){
 if($("#tut-exit-confirm"))return;
 const shade=h("div",{id:"tut-exit-confirm",class:"tut-exit-shade"},[
  h("div",{class:"tut-exit-box"},[
   h("img",{id:"tut-exit-sticker",alt:"Ху Тао грустит"}),
   h("div",{},[h("h3",{text:"Точно завершить обучение?"}),h("p",{text:"Если вы уже знакомы с Amazing Binder или переустановили Windows, можно принудительно пропустить экскурсию. После подтверждения обучение будет отмечено как пройденное."})]),
   h("div",{class:"tut-exit-actions"},[
    h("div",{class:"btn",text:"Нет, продолжить",onclick:()=>shade.remove()}),
    h("div",{class:"btn pri",text:"Да, завершить",onclick:()=>{shade.remove();finishTutorialExperience(true)}})
   ])
  ])
 ]);
 document.body.append(shade);if(TUTORIAL_STICKERS["12"])$("#tut-exit-sticker").src=TUTORIAL_STICKERS["12"];else post("tutorial-sticker","12");
}
function closeTutorial(){showForcedTutorialExitDialog()}
async function finishTutorialExperience(forced=false){
 if(TUTORIAL_EXITING)return;TUTORIAL_EXITING=true;const token=++TUTORIAL_RUN_TOKEN;tutBusy=true;
 const card=$("#tut"),from=TUTORIAL_BUBBLE_RECT||card.getBoundingClientRect(),center={left:innerWidth/2-22,top:innerHeight/2-20,width:44,height:40};
 try{const ok=await animateTutorialLiquidTo(from,center,token,{keepBubble:true,sourceBubble:!!TUTORIAL_BUBBLE_RECT});if(!ok)throw new Error("Финальный жидкий переход не завершился")}catch(e){tutorialDiagnostic(e,"exit-liquid")}
 setTutorialLoader(true,"Возвращаем рабочий интерфейс…");const stage=$("#tut-demo-stage");if(stage){stage.style.transition="opacity .5s ease";stage.style.opacity="0"}
 await tutWait(480);if(token!==TUTORIAL_RUN_TOKEN){TUTORIAL_EXITING=false;return}
 if(tutRequired)persistTutorialProgress(0,true);
 endTutorialSandbox();resetTutorialVisuals();endTutorialMirror();
 GLOBAL_ONBOARDING_COMPLETED=true;PROFILES.onboardingCompleted=true;saveProfiles();post("onboarding-complete");
 const app=$("#app"),shield=$("#tut-final-shield");if(app){app.style.opacity="0";app.style.visibility="visible";app.style.pointerEvents="";app.classList.remove("out");app.classList.add("tut-controls-pop")}
 if(shield)shield.style.display="block";
 await tutWait(460);setTutorialLoader(false);await tutFrame();if(app){app.style.transition="opacity .85s ease";app.style.opacity="1"}
 await tutWait(960);if(shield)shield.style.display="none";
 if(app){app.classList.remove("tut-controls-pop");app.style.opacity="";app.style.transition="";app.style.visibility=""}
 TUTORIAL_BUBBLE_RECT=null;TUTORIAL_EXITING=false;tutBusy=false;post("tutorial-session-end");
 toast(forced?"Обучение пропущено. Можно пользоваться Amazing Binder.":"Обучение завершено. Можно пользоваться Amazing Binder.");
}
function forceCompleteTutorial(){finishTutorialExperience(true)}
function completeTutorial(){finishTutorialExperience(false)}
async function transitionTutorialTo(nextIndex){
 if(tutBusy||nextIndex<0||nextIndex>=TUTORIAL_STEPS.length||nextIndex===tutI)return;
 const token=TUTORIAL_RUN_TOKEN;tutBusy=true;
 let transitionClock=null,transitionClockTimer=null;
 try{
  const card=$("#tut"),from=TUTORIAL_BUBBLE_RECT||card.getBoundingClientRect(),next=TUTORIAL_STEPS[nextIndex],current=TUTORIAL_STEPS[tutI];
  hideTutorialCursor();card.classList.add("tut-interface-pending");card.classList.remove("tut-interface-ready");
  if($("#tut-recovery"))$("#tut-recovery").classList.remove("on");
  const prepare=async()=>{
   if(token!==TUTORIAL_RUN_TOKEN)return null;
   tutI=nextIndex;persistTutorialProgress(tutI,false);tutTab=0;
   renderTutorialStepContent(next);setTutorialSticker(next.sticker);
   card.classList.remove("tut-bubble-shell");card.style.visibility="visible";card.style.opacity="0";
   if(next.layout)card.dataset.layout=next.layout;else card.dataset.layout="default";
   const preTarget=tutorialTarget(next);if(preTarget&&preTarget.scrollIntoView){try{preTarget.scrollIntoView({block:"nearest",inline:"nearest",behavior:"auto"})}catch(e){}}
   await tutFrame();if(token!==TUTORIAL_RUN_TOKEN)return null;
   const dest=placeTutorialCard(next,preTarget,true)||from;
   card.classList.add("tut-interface-pending");card.style.visibility="visible";card.style.opacity="0";
   return dest;
  };
  const dest=await prepare();if(token!==TUTORIAL_RUN_TOKEN||!dest)return;
  transitionClock=$("#tut-tour-clock");
  if(next.motion==="stay"){
   if(transitionClock)transitionClock.textContent="";
   await tutWait(420);if(token!==TUTORIAL_RUN_TOKEN)return;
   card.style.opacity="1";card.style.visibility="visible";card.classList.remove("tut-interface-pending");card.classList.add("on","content-ready","tut-interface-ready");
  }else{
   const fr=from&&typeof from.getBoundingClientRect==="function"?from.getBoundingClientRect():from;
   const dx=(dest.left+dest.width/2)-(fr.left+fr.width/2),dy=(dest.top+dest.height/2)-(fr.top+fr.height/2);
   const travelEstimate=Math.min(1750,Math.max(1080,TUTORIAL_PACE.liquidTravel+Math.hypot(dx,dy)*.20));
   const totalEstimate=TUTORIAL_PACE.liquidGather+travelEstimate+TUTORIAL_PACE.liquidSpread+TUTORIAL_PACE.liquidHold+TUTORIAL_PACE.liquidFade;
   const deadline=Date.now()+totalEstimate;
   const updateCountdown=()=>{if(transitionClock)transitionClock.textContent="Анимация · "+(Math.max(0,deadline-Date.now())/1000).toFixed(1)+" с"};
   updateCountdown();transitionClockTimer=setInterval(updateCountdown,80);
   const moved=await animateTutorialLiquidTo(from,dest,token,{sourceBubble:!!TUTORIAL_BUBBLE_RECT});
   if(transitionClockTimer){clearInterval(transitionClockTimer);transitionClockTimer=null}
   if(transitionClock)transitionClock.textContent="";
   if(!moved||token!==TUTORIAL_RUN_TOKEN){if(token===TUTORIAL_RUN_TOKEN)throw new Error("Liquid transition was cancelled before reveal");return}
   TUTORIAL_BUBBLE_RECT=null;card.classList.remove("tut-bubble-shell","tut-interface-pending");card.style.opacity="";card.style.visibility="visible";card.classList.add("on","content-ready","tut-interface-ready");
  }
  if(token!==TUTORIAL_RUN_TOKEN)return;
  const target=tutorialTarget(next);if(target)updateTutorialSpotlight(target);else clearSpot();
  showTutorialCursorFromPrevious();
  const ok=await runTutorialStepAction(next);if(token!==TUTORIAL_RUN_TOKEN)return;
  if(!ok&&next.action){toast("Не удалось полностью показать этот шаг. Подробности записаны в диагностику.");showTutorialRecovery(new Error("Учебное действие не завершилось: "+next.action),"step-action")}
  if(next.id!=="more-features")await tutWait(TUTORIAL_PACE.stepHold);
  if(token===TUTORIAL_RUN_TOKEN&&next.autoNext&&TUTORIAL_ACTIONS_DONE.has(next.id)&&tutI<TUTORIAL_STEPS.length-1){tutBusy=false;await tutWait(650);if(token===TUTORIAL_RUN_TOKEN&&!tutBusy)transitionTutorialTo(tutI+1)}
 }catch(e){
  if(token===TUTORIAL_RUN_TOKEN){tutorialDiagnostic(e,"transition",{fromStep:tutI,toStep:nextIndex});const card=$("#tut");card.style.visibility="visible";card.style.opacity="1";card.classList.remove("tut-bubble-shell","tut-interface-pending");card.classList.add("on","content-ready","tut-interface-ready");showTutorialRecovery(e,"transition")}
 }finally{if(transitionClockTimer)clearInterval(transitionClockTimer);if(transitionClock)transitionClock.textContent="";if(token===TUTORIAL_RUN_TOKEN)tutBusy=false}
}
// ---------- отрисовка и обработчики ----------
function renderAll(){renderTags();renderScripts();renderEditor();renderCmds();renderHL();renderPrev()}
$("#tag-add").onclick=addTag;
$("#sc-add").onclick=addScript;
$("#b-run").onclick=()=>runScript(curScript());
$$('.nav .ni[data-p]').forEach(n=>{
 n.onclick=()=>go(n.dataset.p);
 n.onkeydown=e=>{if(e.key==="Enter"||e.key===" "){e.preventDefault();go(n.dataset.p)}};
});
function navViewConfig(){return cur==="set"&&DRAFT?DRAFT:S.cfg}
function toggleNavMenu(){const c=navViewConfig();if($("#app").dataset.navMode!=="dynamic")return;applyNav(c.navMode,c.navOrder,!navOpen)}
$("#nav-toggle").onclick=toggleNavMenu;
$("#nav-toggle").onkeydown=e=>{if(e.key==="Enter"||e.key===" "){e.preventDefault();toggleNavMenu()}};
$("#b-help").onclick=()=>openTutorial(0);
$("#b-help").onkeydown=e=>{if(e.key==="Enter"||e.key===" "){e.preventDefault();openTutorial(0)}};
document.addEventListener("pointerdown",e=>{
 if(navOpen&&$("#app").dataset.navMode==="dynamic"&&!e.target.closest("#nav,#nav-toggle")){const c=navViewConfig();applyNav(c.navMode,c.navOrder,false)}
});
window.addEventListener("keydown",e=>{
 if(e.key==="Escape"&&navOpen&&$("#app").dataset.navMode==="dynamic"){const c=navViewConfig();applyNav(c.navMode,c.navOrder,false)}
});
$("#set-save").onclick=saveDraft;
$("#nt-add").onclick=addNote;
$("#bind-search").addEventListener("input",e=>{bindQuery=e.target.value;renderScripts()});
$("#bind-search-clear").onclick=()=>{$("#bind-search").value="";bindQuery="";renderScripts();$("#bind-search").focus()};
$("#nt-import-file").addEventListener("change",async e=>{const file=e.target.files&&e.target.files[0];e.target.value="";await readNoteFile(file)});
$("#paper").addEventListener("input",ntInput);
$("#paper").addEventListener("paste",e=>{e.preventDefault();const t=(e.clipboardData||{getData(){return""}}).getData("text/plain");document.execCommand("insertText",false,t)});
$("#paper").addEventListener("keydown",e=>{
 if(e.key==="Tab"){e.preventDefault();document.execCommand("insertHTML",false,"&emsp;&emsp;");return}
 if(!e.ctrlKey&&!e.metaKey)return;
 const k=e.key.toLowerCase();let cmd="";
 if(k==="b")cmd="bold";else if(k==="i")cmd="italic";else if(k==="u")cmd="underline";
 else if(k==="z")cmd="undo";else if(k==="y")cmd="redo";else if(k==="s"){e.preventDefault();if(!notesReady||notesLoadError){toast("Сохранение недоступно: документы не загружены");return}ntFlush();clearTimeout(ntT);post("notes-save",JSON.stringify(NOTES));toast("Заметка сохранена");return}
 else if(e.shiftKey&&k==="x")cmd="strikeThrough";
 else if(e.shiftKey&&k==="8")cmd="insertUnorderedList";
 else if(e.shiftKey&&k==="7")cmd="insertOrderedList";
 if(cmd){e.preventDefault();ntExec(cmd)}
});
$("#paper").addEventListener("click",e=>{const a=e.target.closest&&e.target.closest("a");if(a&&e.ctrlKey){e.preventDefault();post("open-url",a.href)}});
document.addEventListener("selectionchange",()=>{if(typeof getSelection!=="function")return;const s=getSelection();if(s.rangeCount&&$("#paper").contains(s.anchorNode))ntRange=s.getRangeAt(0).cloneRange()});
$("#prof-btn").onclick=()=>{$("#profbar").classList.contains("open")?closeProfbar():openProfbar()};
$("#profback").onclick=closeProfbar;
document.addEventListener("click",hideCtx);
$("#set-cancel").onclick=()=>{if(!isDirty()){toast("Изменений нет");return}openDraft();applyAccent(S.cfg.accent);applyUiStyle(S.cfg.uiTheme,S.cfg.uiLayout);applyNav(S.cfg.navMode,S.cfg.navOrder);renderSettings();toast("Изменения отменены")};
$("#b-min").onclick=()=>post("hide");
$("#b-x").onclick=()=>post("close");
$("#tut-x").onclick=closeTutorial;
$("#tut-retry").onclick=()=>recoverTutorialAnimation();
$("#tut-skip-motion").onclick=()=>skipTutorialAnimation();
$("#tut-open-diagnostics").onclick=()=>post("tutorial-diagnostics-open");
$$(".tut .tab").forEach(t=>t.onclick=()=>{if(tutBusy)return;tutTab=+t.dataset.t;renderTut(false)});
$("#b-time-ins").onclick=e=>{e.stopPropagation();insTime()};
$("#b-time-all").onclick=e=>{e.stopPropagation();applyAll()};
$("#dly").onchange=readDelay;
$("#dly-u").onchange=e=>setDelayUnit(e.target.value);
$("#b-id").onclick=insId;
$("#b-var").onclick=openVarPicker;
$("#b-pause").onclick=()=>insLine("<pause>");
tipFor($("#b-time"),"Задержка между строками","Вставляет <time ...> отдельной строкой. Единицу выбирают справа: мс, сек или мин (например <time 5с> или <time 1.5мин>). Меньше 3 секунд между строками нельзя по правилам AMAZING ONLINE. «Всем строкам» расставит выбранный интервал между всеми строками.","/me достал рацию.\n<time 3000мс>\n/do Рация в руке.");
tipFor($("#b-id"),"Переменная {id}","Перед запуском появится окно «Введите ID игрока». Число подставится вместо каждого {id}.","/me передал протокол человеку напротив ({id}).");
tipFor($("#b-var"),"Переменная с текстом","Например {звание}. При запуске скрипт спросит, что подставить, запомнит ответ и в следующий раз спросит, оставить значение или изменить. Саму отыгровку менять не нужно.","/me показал удостоверение ({звание} {id}).");
tipFor($("#b-pause"),"Ручная пауза","Отыгровка остановится, пока вы не нажмёте @resume@. @stop@ отменяет её полностью.","/me достал блокнот.\n<pause>\n/me записал данные.");
$("#nm").oninput=e=>{const sc=curScript();if(sc){sc.name=e.target.value;renderScripts();touch()}};
$("#tid").oninput=renderPrev;
const ta=$("#ta");
ta.addEventListener("input",onEdit);
ta.addEventListener("scroll",()=>{const hl=$("#hl");hl.scrollTop=ta.scrollTop;hl.scrollLeft=ta.scrollLeft});
ta.addEventListener("mouseleave",hideTip);
ta.addEventListener("mousemove",e=>{
 const hit=$$(".er",$("#hl")).find(n=>Array.from(n.getClientRects()).some(r=>e.clientX>=r.left&&e.clientX<=r.right&&e.clientY>=r.top&&e.clientY<=r.bottom));
 if(hit){const er=ERRS[+hit.dataset.e];showTip(e.clientX+12,e.clientY+18,er.l==="y"?"Предупреждение":er.l==="t"?"Нарушение правил сервера":"Ошибка в отыгровке",er.m,er.l)}
 else hideTip();
});
const xb=$("#b-x");
const glow=e=>{const r=xb.getBoundingClientRect();xb.style.setProperty("--mx",(e.clientX-r.left)+"px");xb.style.setProperty("--my",(e.clientY-r.top)+"px")};
xb.addEventListener("mouseenter",glow);xb.addEventListener("mousemove",glow);
$("#tb").addEventListener("mousedown",e=>{if(e.button===0&&!e.target.closest(".wb,.profbtn,.nav-trigger,.helpbtn"))post("drag")});
$$(".g").forEach(g=>g.addEventListener("mousedown",e=>{if(e.button===0){e.preventDefault();post("resize",g.dataset.d)}}));
let rafN=0;(function f(){rafN++;requestAnimationFrame(f)})();
function diag(w){try{post("diag",w+": raf="+rafN+" opacity="+getComputedStyle($("#app")).opacity+" size="+innerWidth+"x"+innerHeight+" dpr="+devicePixelRatio+" vis="+document.visibilityState+" nodes="+document.getElementsByTagName("*").length+" tags="+S.tags.length)}catch(e){post("jserr","diag: "+e.message)}}
setTimeout(()=>diag("start"),1500);
let lastClk=0;
document.addEventListener("mousedown",e=>{
 if(e.button!==0||!e.target.closest(".btn,.ib,.tag,.sc,.cmd,.wb,.mini,.kb,.tab,.ni,.tg,.chip,.swatch,.pcard,.profbtn,.nav-trigger,.helpbtn")||e.target.closest("[data-nosound]"))return;
 const n=Date.now();if(n-lastClk<60)return;lastClk=n;
 if(S.cfg.sound!==false)playClick(S.cfg.soundFile);
},true);
document.body.append($("#tip"),$("#toast"));   // выше окон настроек и журнала
$$("[data-i]").forEach(n=>{n.classList.add("ico");n.innerHTML=svg(n.dataset.i,+n.dataset.s||18)});
$("#ver").textContent="RP-биндер v"+APP_VERSION;
renderAll();renderKeys();
post("ready");
</script>
</body>
</html>
@@END_HTML@@
*/
