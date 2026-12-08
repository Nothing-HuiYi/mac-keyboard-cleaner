// 键盘清洁（KeyboardCleaner）
//
// 擦拭 Mac 键盘 / 触控板时锁定全部输入：
//   • 拦截所有键盘、触控板、鼠标事件，包括 esc、F1–F12 以及它们的
//     亮度 / 调度中心 / 聚焦 / 听写 / 勿扰 / 媒体 / 音量等系统功能
//   • 隐藏程序坞与菜单栏，禁用 ⌘Tab、强制退出、注销等系统快捷操作
//   • 鼠标指针始终固定在屏幕中央
//   • 每个键累计按够 Config.pressesPerKey 次（长按也算）后才点亮，顶部显示清洁进度
//   • 全部键位清洁完成（进度 100%）后自动退出；中途只有 ⌘ + Q 可以退出
//
// 构建：在本文件夹双击 build.command，或在终端运行  bash build.command

import Cocoa
import IOKit.pwr_mgt

// MARK: - 配置

enum Config {
    /// 每个键需要累计按几次才算擦拭完成并点亮
    static let pressesPerKey = 5
    /// 长按也计数：按住超过 holdDelay 秒后，每隔 holdInterval 秒再算一次
    /// （所有键都适用，包括 shift、command、fn 和顶排功能键；不依赖系统的“按键重复”设置）
    static let countLongPress = true
    static let holdDelay: TimeInterval = 0.3
    static let holdInterval: TimeInterval = 0.15
    /// 一次长按最多计数多久，防止万一漏掉“松开”事件时一直计数
    static let maxHoldDuration: TimeInterval = 3
    /// 全部键位清洁完成后，倒数几秒自动退出（0 = 立即退出）
    static let autoQuitDelay = 3
    /// 同一个键两次计数之间的最短间隔（秒），过滤一次按压触发的多个事件
    static let debounceInterval: TimeInterval = 0.04
}

// MARK: - 键盘布局（MacBook 美式 ANSI 布局；单位 1 = 一个字母键宽）

struct KeyCap {
    let id: Int          // 规范键码；-1 表示只做展示、不计入进度
    let label: String
    let sub: String
    let frame: CGRect
    var counted: Bool { id >= 0 }
}

enum KeyboardLayout {
    static let width: CGFloat = 14.5
    static let functionRowHeight: CGFloat = 0.72
    static let height: CGFloat = functionRowHeight + 5
    static let keys: [KeyCap] = makeKeys()

    private struct Spec {
        let id: Int, label: String, sub: String, width: CGFloat
    }

    private static func k(_ id: Int, _ label: String, _ sub: String = "", _ width: CGFloat = 1) -> Spec {
        Spec(id: id, label: label, sub: sub, width: width)
    }

    private static func makeKeys() -> [KeyCap] {
        var result: [KeyCap] = []
        var y: CGFloat = 0

        func addRow(height: CGFloat, _ specs: [Spec]) {
            var x: CGFloat = 0
            for s in specs {
                result.append(KeyCap(id: s.id, label: s.label, sub: s.sub,
                                     frame: CGRect(x: x, y: y, width: s.width, height: height)))
                x += s.width
            }
            y += height
        }

        addRow(height: functionRowHeight, [
            k(53, "esc", "", 1.5),
            k(122, "F1", "亮度−"), k(120, "F2", "亮度+"), k(99, "F3", "调度中心"), k(118, "F4", "聚焦"),
            k(96, "F5", "听写"), k(97, "F6", "勿扰"), k(98, "F7", "上一首"), k(100, "F8", "播放"),
            k(101, "F9", "下一首"), k(109, "F10", "静音"), k(103, "F11", "音量−"), k(111, "F12", "音量+"),
            k(-1, "Touch ID"),
        ])
        addRow(height: 1, [
            k(50, "`", "~"), k(18, "1", "!"), k(19, "2", "@"), k(20, "3", "#"), k(21, "4", "$"),
            k(23, "5", "%"), k(22, "6", "^"), k(26, "7", "&"), k(28, "8", "*"), k(25, "9", "("),
            k(29, "0", ")"), k(27, "-", "_"), k(24, "=", "+"), k(51, "delete", "⌫", 1.5),
        ])
        addRow(height: 1, [
            k(48, "tab", "⇥", 1.5),
            k(12, "Q"), k(13, "W"), k(14, "E"), k(15, "R"), k(17, "T"), k(16, "Y"),
            k(32, "U"), k(34, "I"), k(31, "O"), k(35, "P"),
            k(33, "[", "{"), k(30, "]", "}"), k(42, "\\", "|"),
        ])
        addRow(height: 1, [
            k(57, "中/英", "⇪", 1.8),
            k(0, "A"), k(1, "S"), k(2, "D"), k(3, "F"), k(5, "G"), k(4, "H"),
            k(38, "J"), k(40, "K"), k(37, "L"), k(41, ";", ":"), k(39, "'", "\""),
            k(36, "return", "↩", 1.7),
        ])
        addRow(height: 1, [
            k(56, "shift", "⇧", 2.3),
            k(6, "Z"), k(7, "X"), k(8, "C"), k(9, "V"), k(11, "B"), k(45, "N"), k(46, "M"),
            k(43, ",", "<"), k(47, ".", ">"), k(44, "/", "?"),
            k(60, "shift", "⇧", 2.2),
        ])

        // 最下排：修饰键 + 空格 + 倒 T 方向键
        var x: CGFloat = 0
        let bottom = [
            k(63, "fn", "🌐"), k(59, "control", "⌃"), k(58, "option", "⌥"), k(55, "command", "⌘", 1.25),
            k(49, "", "", 5), k(54, "command", "⌘", 1.25), k(61, "option", "⌥"),
        ]
        for s in bottom {
            result.append(KeyCap(id: s.id, label: s.label, sub: s.sub,
                                 frame: CGRect(x: x, y: y, width: s.width, height: 1)))
            x += s.width
        }
        result.append(KeyCap(id: 123, label: "◀", sub: "", frame: CGRect(x: x, y: y, width: 1, height: 1)))
        result.append(KeyCap(id: 126, label: "▲", sub: "", frame: CGRect(x: x + 1, y: y, width: 1, height: 0.5)))
        result.append(KeyCap(id: 125, label: "▼", sub: "", frame: CGRect(x: x + 1, y: y + 0.5, width: 1, height: 0.5)))
        result.append(KeyCap(id: 124, label: "▶", sub: "", frame: CGRect(x: x + 2, y: y, width: 1, height: 1)))
        return result
    }
}

// MARK: - 键码映射

enum KeyMap {
    static let quitKeyCode = 12   // Q

    /// 顶排键在“媒体键模式”下发出的特殊键码 → 布局中的键位
    static let keyCodeAliases: [Int: Int] = [
        145: 122,   // 亮度 −     → F1
        144: 120,   // 亮度 +     → F2
        160: 99,    // 调度中心   → F3
        131: 118,   // 启动台     → F4（旧机型）
        177: 118,   // 聚焦搜索   → F4（新机型）
        176: 96,    // 听写       → F5
        178: 97,    // 勿扰模式   → F6
        179: 63,    // 地球仪键   → fn
        10: 50,     // ISO 键盘左上角 § → `
    ]

    /// NX_SYSDEFINED 媒体键（亮度、背光、播放、音量…）→ 布局中的键位
    static let systemKeyAliases: [Int: Int] = [
        3: 122,     // 亮度 −
        2: 120,     // 亮度 +
        13: 118,    // 启动台
        22: 96,     // 键盘背光 −（旧机型 F5）
        21: 97,     // 键盘背光 +（旧机型 F6）
        20: 98, 18: 98,     // 倒回 / 上一首
        16: 100,            // 播放 / 暂停
        19: 101, 17: 101,   // 快进 / 下一首
        7: 109,     // 静音
        1: 103,     // 音量 −
        0: 111,     // 音量 +
    ]

    static func layoutID(forKeyCode code: Int) -> Int {
        keyCodeAliases[code] ?? code
    }

    /// flagsChanged 事件：判断这次是“按下”某个修饰键（而不是松开）
    static func isModifierDown(keyCode: Int, flags: CGEventFlags) -> Bool {
        let raw = flags.rawValue
        let hasDeviceBits = (raw & 0x207F) != 0
        func side(_ bit: UInt64, _ generic: CGEventFlags) -> Bool {
            hasDeviceBits ? (raw & bit) != 0 : flags.contains(generic)
        }
        switch keyCode {
        case 56: return side(0x02, .maskShift)       // 左 shift
        case 60: return side(0x04, .maskShift)       // 右 shift
        case 59: return side(0x01, .maskControl)     // 左 control
        case 62: return side(0x2000, .maskControl)   // 右 control
        case 58: return side(0x20, .maskAlternate)   // 左 option
        case 61: return side(0x40, .maskAlternate)   // 右 option
        case 55: return side(0x08, .maskCommand)     // 左 command
        case 54: return side(0x10, .maskCommand)     // 右 command
        case 63: return flags.contains(.maskSecondaryFn)
        default: return false
        }
    }
}

// MARK: - 输入拦截（CGEventTap，运行在独立线程，界面卡顿也不会漏放事件）

private func eventTapCallback(proxy: CGEventTapProxy, type: CGEventType, event: CGEvent,
                              userInfo: UnsafeMutableRawPointer?) -> Unmanaged<CGEvent>? {
    InputBlocker.shared.handle(type: type, event: event)
}

final class InputBlocker {
    static let shared = InputBlocker()

    private var tap: CFMachPort?
    private var quitting = false

    /// 正在按住的键（只在拦截线程里读写）
    private var held: [Int: HoldInfo] = [:]

    private struct HoldInfo {
        let since: TimeInterval
        var lastCount: TimeInterval
    }

    /// 备用事件掩码：万一系统不接受“全部事件”掩码时使用
    private static let fallbackMask: CGEventMask = {
        let types: [UInt64] = [1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 14, 18, 19, 20,
                               22, 25, 26, 27, 29, 30, 31, 32, 34]
        return types.reduce(CGEventMask(0)) { $0 | (CGEventMask(1) << $1) }
    }()

    func start() -> Bool {
        if tap != nil { return true }
        guard let port = makeTap(mask: CGEventMask.max) ?? makeTap(mask: Self.fallbackMask) else {
            return false
        }
        guard let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, port, 0) else {
            CFMachPortInvalidate(port)
            return false
        }
        tap = port
        let thread = Thread {
            CFRunLoopAddSource(CFRunLoopGetCurrent(), source, .commonModes)
            CGEvent.tapEnable(tap: port, enable: true)
            // 长按计数的计时器也跑在拦截线程上，和按下/松开事件严格按顺序处理
            let holdTimer = Timer(timeInterval: 0.03, repeats: true) { _ in
                InputBlocker.shared.checkHeldKeys()
            }
            RunLoop.current.add(holdTimer, forMode: .common)
            CFRunLoopRun()
        }
        thread.name = "KeyboardCleaner.EventTap"
        thread.qualityOfService = .userInteractive
        thread.start()
        return true
    }

    func stop() {
        if let tap = tap { CGEvent.tapEnable(tap: tap, enable: false) }
    }

    private func makeTap(mask: CGEventMask) -> CFMachPort? {
        CGEvent.tapCreate(tap: .cghidEventTap,
                          place: .headInsertEventTap,
                          options: .defaultTap,
                          eventsOfInterest: mask,
                          callback: eventTapCallback,
                          userInfo: nil)
    }

    fileprivate func handle(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        switch type {
        case .tapDisabledByTimeout, .tapDisabledByUserInput:
            // 系统临时关闭了拦截（例如超时），立刻重新打开
            if !quitting, let tap = tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return Unmanaged.passUnretained(event)

        case .keyDown:
            let code = Int(event.getIntegerValueField(.keyboardEventKeycode))
            if code == KeyMap.quitKeyCode && event.flags.contains(.maskCommand) {
                requestQuit()
                return nil
            }
            pressed(KeyMap.layoutID(forKeyCode: code))

        case .keyUp:
            let code = Int(event.getIntegerValueField(.keyboardEventKeycode))
            released(KeyMap.layoutID(forKeyCode: code))

        case .flagsChanged:
            let code = Int(event.getIntegerValueField(.keyboardEventKeycode))
            let id = KeyMap.layoutID(forKeyCode: code)
            if code == 57 {
                // 大写锁定：系统只报告“切换”，不报告松开，只能按次数计
                report(id)
            } else if KeyMap.isModifierDown(keyCode: code, flags: event.flags) {
                pressed(id)
            } else {
                released(id)
            }

        default:
            // 14 = NX_SYSDEFINED：亮度、音量、媒体、键盘背光等顶排功能键
            if type.rawValue == 14 { handleSystemDefined(event) }
        }
        // 其余一律吞掉：系统和任何应用都收不到（鼠标移动、点击、滚动、手势等）
        return nil
    }

    private func handleSystemDefined(_ event: CGEvent) {
        // 注意：这里绝不能调用 NSEvent(cgEvent:) 等 AppKit 接口，原因见 SystemEventDecoder 的说明
        guard let data1 = SystemEventDecoder.data1(of: event) else {
            // 标定失败时的退路：复制一份交给主线程解析，只计按下次数
            guard let copy = event.copy() else { return }
            Task { @MainActor in
                guard let id = SystemEventDecoder.pressedKeyOnMainThread(copy) else { return }
                (NSApp.delegate as? AppDelegate)?.keyPressed(id)
            }
            return
        }
        guard let id = KeyMap.systemKeyAliases[(data1 >> 16) & 0xFFFF] else { return }
        switch (data1 >> 8) & 0xFF {
        case 0x0A: pressed(id)
        case 0x0B: released(id)
        default: break
        }
    }

    /// 按下：第一次按下立刻计一次；系统自己的“自动重复”事件忽略，长按由 checkHeldKeys 计数
    private func pressed(_ id: Int) {
        guard held[id] == nil else { return }
        let now = ProcessInfo.processInfo.systemUptime
        held[id] = HoldInfo(since: now, lastCount: now)
        report(id)
    }

    private func released(_ id: Int) {
        held[id] = nil
    }

    /// 每 30 毫秒检查一次仍被按住的键，按住够久就继续计数
    fileprivate func checkHeldKeys() {
        guard !quitting, !held.isEmpty else { return }
        let now = ProcessInfo.processInfo.systemUptime
        for (id, info) in held {
            if now - info.since > Config.maxHoldDuration {
                held[id] = nil
            } else if Config.countLongPress,
                      now - info.since >= Config.holdDelay,
                      now - info.lastCount >= Config.holdInterval {
                held[id]?.lastCount = now
                report(id)
            }
        }
    }

    private func report(_ id: Int) {
        Task { @MainActor in
            (NSApp.delegate as? AppDelegate)?.keyPressed(id)
        }
    }

    private func requestQuit() {
        quitting = true
        // 先在这个线程里直接恢复输入，即使主线程卡住也能退出
        if let tap = tap { CGEvent.tapEnable(tap: tap, enable: false) }
        CGAssociateMouseAndMouseCursorPosition(1)
        Task { @MainActor in NSApp.terminate(nil) }
        DispatchQueue.global().asyncAfter(deadline: .now() + 2) { exit(0) }
    }
}

// MARK: - 系统功能键（NX_SYSDEFINED）解码
//
// 亮度、音量、播放等顶排功能键发出的是“系统定义事件”，是哪个键、按下还是松开都藏在 data1 里。
// 常规读法是 NSEvent(cgEvent:)，但它会顺带运行系统输入法（HIToolbox）的代码：
// 遇到大写锁定（中/英）键时，输入法会在当前线程挂一个“切换中/英”的计时器，
// 计时器在拦截线程上触发、而输入法要求必须在主线程运行，于是整个程序崩溃（macOS 27 实测）。
//
// 解决办法：启动时在主线程用两个内容已知的事件“标定”出 data1 在 CGEvent 里的位置，
// 之后拦截线程直接按位置读取，完全不碰 AppKit 和输入法代码。

enum SystemEventDecoder {
    private enum Method {
        case field(CGEventField)                    // 某个整数字段正好就是 data1
        case blob(offset: Int, bigEndian: Bool)     // data1 在事件序列化数据里的位置
    }

    /// 在主线程启动拦截之前设置一次，之后只读
    private static var method: Method?

    /// 在主线程调用：找出读取 data1 的办法
    @MainActor
    static func calibrate() {
        guard method == nil else { return }
        let magics: [UInt32] = [0x5A3C_0A00, 0x2B7E_0B00]   // 键码 0x5A3C / 0x2B7E 不对应任何真实按键
        let events = magics.compactMap { makeEvent(data1: Int($0)) }
        guard events.count == magics.count else { return }

        // ① 公开的整数字段里能否直接读到
        for raw in UInt32(0) ..< 256 {
            guard let field = CGEventField(rawValue: raw) else { continue }
            let matches = zip(events, magics).allSatisfy { event, magic in
                UInt32(truncatingIfNeeded: event.getIntegerValueField(field)) == magic
            }
            if matches {
                method = .field(field)
                return
            }
        }

        // ② 在事件的序列化数据里找位置（两个标定事件必须在同一位置、同一字节序上都对得上）
        let blobs = events.compactMap { event -> Data? in
            guard let cf = event.data else { return nil }
            return cf as Data
        }
        guard blobs.count == magics.count, let length = blobs.map({ $0.count }).min(), length >= 4 else {
            return
        }
        for offset in 0 ... (length - 4) {
            for bigEndian in [false, true] {
                let matches = zip(blobs, magics).allSatisfy { blob, magic in
                    read32(blob, at: offset, bigEndian: bigEndian) == magic
                }
                if matches {
                    method = .blob(offset: offset, bigEndian: bigEndian)
                    return
                }
            }
        }
    }

    /// 可以在任意线程调用；标定失败时返回 nil
    static func data1(of event: CGEvent) -> Int? {
        switch method {
        case .field(let field)?:
            return Int(UInt32(truncatingIfNeeded: event.getIntegerValueField(field)))
        case .blob(let offset, let bigEndian)?:
            guard let cf = event.data else { return nil }
            return read32(cf as Data, at: offset, bigEndian: bigEndian).map { Int($0) }
        case nil:
            return nil
        }
    }

    /// 标定失败时的退路：只能在主线程调用
    @MainActor
    static func pressedKeyOnMainThread(_ event: CGEvent) -> Int? {
        guard let ns = NSEvent(cgEvent: event), ns.type == .systemDefined, ns.subtype.rawValue == 8 else {
            return nil
        }
        let data1 = ns.data1
        guard ((data1 >> 8) & 0xFF) == 0x0A else { return nil }
        return KeyMap.systemKeyAliases[(data1 >> 16) & 0xFFFF]
    }

    @MainActor
    private static func makeEvent(data1: Int) -> CGEvent? {
        NSEvent.otherEvent(with: .systemDefined, location: .zero, modifierFlags: [],
                           timestamp: 0, windowNumber: 0, context: nil,
                           subtype: 8, data1: data1, data2: -1)?.cgEvent
    }

    private static func read32(_ data: Data, at offset: Int, bigEndian: Bool) -> UInt32? {
        guard offset >= 0, offset + 4 <= data.count else { return nil }
        let start = data.startIndex + offset
        let b = [UInt8](data[start ..< start + 4])
        let b0 = UInt32(b[0]), b1 = UInt32(b[1]), b2 = UInt32(b[2]), b3 = UInt32(b[3])
        return bigEndian
            ? (b0 << 24) | (b1 << 16) | (b2 << 8) | b3
            : (b3 << 24) | (b2 << 16) | (b1 << 8) | b0
    }
}

// MARK: - 清洁进度

final class CleaningState {
    private let ids: Set<Int>
    let total: Int
    private(set) var counts: [Int: Int] = [:]
    private(set) var flashStart: [Int: TimeInterval] = [:]
    private var lastCounted: [Int: TimeInterval] = [:]
    private(set) var cleaned = 0

    init() {
        ids = Set(KeyboardLayout.keys.filter { $0.counted }.map { $0.id })
        total = ids.count
    }

    var fraction: CGFloat { total == 0 ? 0 : CGFloat(cleaned) / CGFloat(total) }
    var isComplete: Bool { cleaned >= total }

    func progress(of id: Int) -> CGFloat {
        min(1, CGFloat(counts[id] ?? 0) / CGFloat(max(1, Config.pressesPerKey)))
    }

    /// 记录一次按键；返回 false 表示这个键不在布局里或属于重复事件
    func register(_ id: Int) -> Bool {
        guard ids.contains(id) else { return false }
        let now = ProcessInfo.processInfo.systemUptime
        if let last = lastCounted[id], now - last < Config.debounceInterval { return false }
        lastCounted[id] = now
        flashStart[id] = now
        let count = (counts[id] ?? 0) + 1
        counts[id] = count
        if count == max(1, Config.pressesPerKey) { cleaned += 1 }
        return true
    }

    func hasFlash(newerThan time: TimeInterval) -> Bool {
        flashStart.values.contains { $0 > time }
    }
}

// MARK: - 配色

enum Palette {
    static let background    = hex(0x0C0E11)
    static let plate         = hex(0x16191E)
    static let plateBorder   = hex(0x23272E)
    static let key           = hex(0x262A31)
    static let keyBorder     = hex(0x363B44)
    static let keyDisabled   = hex(0x1A1D22)
    static let track         = hex(0x2A2F37)
    static let accent        = hex(0x3DDC97)
    static let accentBorder  = hex(0x8AF5C6)
    static let textPrimary   = hex(0xF2F4F7)
    static let textSecondary = hex(0x8C939E)
    static let textKey       = hex(0xC9CED6)
    static let textDim       = hex(0x5B626C)
    static let textOnAccent  = hex(0x07301F)

    static func hex(_ value: UInt32) -> NSColor {
        NSColor(srgbRed: CGFloat((value >> 16) & 0xFF) / 255,
                green: CGFloat((value >> 8) & 0xFF) / 255,
                blue: CGFloat(value & 0xFF) / 255,
                alpha: 1)
    }
}

// MARK: - 主界面

final class CleanerView: NSView {
    private enum Align { case left, center, right }

    private let state: CleaningState
    private var shownFraction: CGFloat = 0
    private var animationTimer: Timer?
    private let flashDuration: TimeInterval = 0.3

    /// 全部完成后的自动退出倒计时（秒）；nil 表示还没开始倒计时
    var autoQuitRemaining: Int? {
        didSet { needsDisplay = true }
    }

    init(frame: NSRect, state: CleaningState) {
        self.state = state
        super.init(frame: frame)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) 未实现") }

    override var isFlipped: Bool { true }
    override var isOpaque: Bool { true }

    func keyRegistered() {
        needsDisplay = true
        guard animationTimer == nil else { return }
        let timer = Timer(timeInterval: 1.0 / 60.0, target: self, selector: #selector(tick),
                          userInfo: nil, repeats: true)
        RunLoop.main.add(timer, forMode: .common)
        animationTimer = timer
    }

    @objc private func tick() {
        let target = state.fraction
        let diff = target - shownFraction
        shownFraction = abs(diff) < 0.001 ? target : shownFraction + diff * 0.15
        needsDisplay = true
        let now = ProcessInfo.processInfo.systemUptime
        if shownFraction == target && !state.hasFlash(newerThan: now - flashDuration) {
            animationTimer?.invalidate()
            animationTimer = nil
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        let b = bounds
        Palette.background.setFill()
        NSBezierPath(rect: b).fill()

        let now = ProcessInfo.processInfo.systemUptime
        let complete = state.isComplete
        let cx = b.midX

        // —— 顶部：标题 + 进度条 ——
        var y = max(36, b.height * 0.065)
        y += drawText(complete ? "清洁完成" : "键盘清洁模式",
                      font: .systemFont(ofSize: 34, weight: .semibold),
                      color: complete ? Palette.accent : Palette.textPrimary,
                      x: cx, top: y, align: .center).height + 6
        let subtitle: String
        if !complete {
            subtitle = "键盘、触控板和鼠标已全部锁定，可以放心擦拭"
        } else if let seconds = autoQuitRemaining, seconds > 0 {
            subtitle = "全部键位都已擦拭到位，\(seconds) 秒后自动退出"
        } else {
            subtitle = "全部键位都已擦拭到位，正在退出…"
        }
        y += drawText(subtitle, font: .systemFont(ofSize: 16),
                      color: complete ? Palette.textPrimary : Palette.textSecondary,
                      x: cx, top: y, align: .center).height + 24

        let barWidth = min(b.width * 0.6, 860)
        let bar = NSRect(x: cx - barWidth / 2, y: y, width: barWidth, height: 12)
        Palette.track.setFill()
        NSBezierPath(roundedRect: bar, xRadius: 6, yRadius: 6).fill()
        if shownFraction > 0 {
            let fill = NSRect(x: bar.minX, y: bar.minY,
                              width: max(bar.height, bar.width * shownFraction), height: bar.height)
            Palette.accent.setFill()
            NSBezierPath(roundedRect: fill, xRadius: 6, yRadius: 6).fill()
        }
        y = bar.maxY + 12
        let countFont = NSFont.monospacedDigitSystemFont(ofSize: 15, weight: .medium)
        drawText("已清洁 \(state.cleaned) / \(state.total) 个键位", font: countFont,
                 color: Palette.textPrimary, x: bar.minX, top: y, align: .left)
        drawText("\(Int(state.fraction * 100))%", font: countFont,
                 color: complete ? Palette.accent : Palette.textSecondary, x: bar.maxX, top: y, align: .right)
        y += 40

        // —— 底部提示 ——
        let footerTop = b.height - 64
        let holdNote = Config.countLongPress ? "（长按也算）" : ""
        drawText("每个键累计按 \(Config.pressesPerKey) 次后点亮\(holdNote)   ·   全部完成后自动退出   ·   按 ⌘ + Q 可随时退出",
                 font: .systemFont(ofSize: 14, weight: .medium), color: Palette.textSecondary,
                 x: cx, top: footerTop, align: .center)
        drawText("电源键 / Touch ID 由硬件直接处理，无法锁定，擦拭时请避开",
                 font: .systemFont(ofSize: 12), color: Palette.textDim,
                 x: cx, top: footerTop + 24, align: .center)

        // —— 中间：键盘 ——
        let pad: CGFloat = 0.3
        let areaTop = y
        let areaHeight = max(120, footerTop - 24 - areaTop)
        let unitByWidth = min(b.width * 0.88, 1500) / (KeyboardLayout.width + pad * 2)
        let unitByHeight = areaHeight / (KeyboardLayout.height + pad * 2)
        let unit = max(10, min(unitByWidth, unitByHeight))
        let plateWidth = (KeyboardLayout.width + pad * 2) * unit
        let plateHeight = (KeyboardLayout.height + pad * 2) * unit
        let plate = NSRect(x: cx - plateWidth / 2, y: areaTop + (areaHeight - plateHeight) / 2,
                           width: plateWidth, height: plateHeight)
        let platePath = NSBezierPath(roundedRect: plate, xRadius: unit * 0.4, yRadius: unit * 0.4)
        Palette.plate.setFill()
        platePath.fill()
        Palette.plateBorder.setStroke()
        platePath.lineWidth = 1
        platePath.stroke()

        let origin = NSPoint(x: plate.minX + pad * unit, y: plate.minY + pad * unit)
        for key in KeyboardLayout.keys {
            drawKey(key, origin: origin, unit: unit, now: now)
        }
    }

    private func drawKey(_ key: KeyCap, origin: NSPoint, unit: CGFloat, now: TimeInterval) {
        let gap = unit * 0.06
        let rect = NSRect(x: origin.x + key.frame.minX * unit, y: origin.y + key.frame.minY * unit,
                          width: key.frame.width * unit, height: key.frame.height * unit)
            .insetBy(dx: gap, dy: gap)
        let radius = min(unit * 0.14, rect.height * 0.3)
        let path = NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius)

        guard key.counted else {
            Palette.keyDisabled.setFill()
            path.fill()
            Palette.keyBorder.setStroke()
            path.lineWidth = 1
            path.setLineDash([4, 3], count: 2, phase: 0)
            path.stroke()
            drawLabels(key, in: rect, unit: unit, color: Palette.textDim)
            return
        }

        let progress = state.progress(of: key.id)
        let lit = progress >= 1

        if lit {
            // 已点亮：外圈柔光 + 实色填充
            let glow = NSBezierPath(roundedRect: rect.insetBy(dx: -2, dy: -2),
                                    xRadius: radius + 2, yRadius: radius + 2)
            Palette.accent.withAlphaComponent(0.25).setStroke()
            glow.lineWidth = 3
            glow.stroke()
            Palette.accent.setFill()
            path.fill()
        } else {
            Palette.key.setFill()
            path.fill()
            if progress > 0 {
                // 未点亮前只在键帽底部显示一条细小的计数条
                let barHeight = max(2, unit * 0.035)
                let track = NSRect(x: rect.minX + rect.width * 0.2, y: rect.maxY - max(4, unit * 0.09),
                                   width: rect.width * 0.6, height: barHeight)
                Palette.keyDisabled.setFill()
                NSBezierPath(roundedRect: track, xRadius: barHeight / 2, yRadius: barHeight / 2).fill()
                var filled = track
                filled.size.width *= progress
                Palette.accent.withAlphaComponent(0.85).setFill()
                NSBezierPath(roundedRect: filled, xRadius: barHeight / 2, yRadius: barHeight / 2).fill()
            }
        }

        path.lineWidth = 1
        (lit ? Palette.accentBorder : Palette.keyBorder).setStroke()
        path.stroke()

        // 按下瞬间的描边闪烁：只表示“检测到输入”，不算点亮
        if let start = state.flashStart[key.id] {
            let t = now - start
            if t >= 0 && t < flashDuration {
                let alpha = CGFloat(0.9 * (1 - t / flashDuration))
                NSColor.white.withAlphaComponent(alpha).setStroke()
                path.lineWidth = 2
                path.stroke()
            }
        }

        drawLabels(key, in: rect, unit: unit, color: lit ? Palette.textOnAccent : Palette.textKey)
    }

    private func drawLabels(_ key: KeyCap, in rect: NSRect, unit: CGFloat, color: NSColor) {
        let isShort = key.label.count <= 2
        let mainSize: CGFloat
        if key.frame.height < 0.6 {
            mainSize = unit * 0.2            // 半高方向键
        } else if key.frame.height < 0.9 {
            mainSize = unit * 0.17           // 功能键排
        } else {
            mainSize = isShort ? unit * 0.3 : unit * 0.16
        }
        let mainFont = NSFont.systemFont(ofSize: max(7, mainSize), weight: isShort ? .medium : .regular)
        let subFont = NSFont.systemFont(ofSize: max(6, unit * (key.frame.height < 0.9 ? 0.13 : 0.15)))

        if key.sub.isEmpty {
            drawCentered(key.label, font: mainFont, color: color, center: NSPoint(x: rect.midX, y: rect.midY))
        } else {
            drawCentered(key.sub, font: subFont, color: color.withAlphaComponent(0.7),
                         center: NSPoint(x: rect.midX, y: rect.minY + rect.height * 0.32))
            drawCentered(key.label, font: mainFont, color: color,
                         center: NSPoint(x: rect.midX, y: rect.minY + rect.height * 0.68))
        }
    }

    @discardableResult
    private func drawText(_ text: String, font: NSFont, color: NSColor,
                          x: CGFloat, top: CGFloat, align: Align) -> NSSize {
        let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color]
        let string = text as NSString
        let size = string.size(withAttributes: attrs)
        let originX: CGFloat
        switch align {
        case .left: originX = x
        case .center: originX = x - size.width / 2
        case .right: originX = x - size.width
        }
        string.draw(at: NSPoint(x: originX, y: top), withAttributes: attrs)
        return size
    }

    private func drawCentered(_ text: String, font: NSFont, color: NSColor, center: NSPoint) {
        guard !text.isEmpty else { return }
        let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color]
        let string = text as NSString
        let size = string.size(withAttributes: attrs)
        string.draw(at: NSPoint(x: center.x - size.width / 2, y: center.y - size.height / 2),
                    withAttributes: attrs)
    }
}

/// 外接显示器上显示的遮罩
final class SecondaryScreenView: NSView {
    override var isFlipped: Bool { true }
    override var isOpaque: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        Palette.background.setFill()
        NSBezierPath(rect: bounds).fill()
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 18, weight: .medium),
            .foregroundColor: Palette.textDim,
        ]
        let text = "键盘清洁模式进行中 · 按 ⌘ + Q 退出" as NSString
        let size = text.size(withAttributes: attrs)
        text.draw(at: NSPoint(x: bounds.midX - size.width / 2, y: bounds.midY - size.height / 2),
                  withAttributes: attrs)
    }
}

final class LockWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

// MARK: - 应用

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let state = CleaningState()
    private var lockWindows: [NSWindow] = []
    private weak var cleanerView: CleanerView?
    private var permissionWindow: NSWindow?
    private var permissionTimer: Timer?
    private var cursorTimer: Timer?
    private var autoQuitTimer: Timer?
    private var autoQuitRemaining = 0
    private var sleepAssertion: IOPMAssertionID = 0
    private var isCleaning = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        installMenu()
        if AXIsProcessTrusted() {
            startCleaning()
        } else {
            resetStalePermission()
            showPermissionWindow()
            // 弹出系统自带的“辅助功能”授权提示
            _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
        }
    }

    /// 每次重新编译或更新，macOS 都会把本程序当成一个新程序：
    /// 系统设置里那个“已打开”的开关其实属于旧版本，对新版本无效，再怎么开也没用。
    /// 所以没有权限时先清掉本程序的旧授权记录，让系统重新登记当前版本，用户只需再打开一次开关。
    /// （只清除本程序自己的记录，不影响其他应用。）
    private func resetStalePermission() {
        guard let bundleID = Bundle.main.bundleIdentifier else { return }
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/tccutil")
        task.arguments = ["reset", "Accessibility", bundleID]
        task.standardOutput = FileHandle.nullDevice
        task.standardError = FileHandle.nullDevice
        do {
            try task.run()
            task.waitUntilExit()
        } catch {
            // 清除失败也不要紧，界面上会提示手动删除旧记录
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { !isCleaning }

    func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool { true }

    func applicationDidResignActive(_ notification: Notification) {
        // 万一被别的程序抢走前台，立刻抢回来
        if isCleaning { perform(#selector(reactivate), with: nil, afterDelay: 0.2) }
    }

    func applicationWillTerminate(_ notification: Notification) {
        stopCleaning()
    }

    /// 由拦截线程转发过来的一次按键
    func keyPressed(_ id: Int) {
        guard isCleaning, state.register(id) else { return }
        cleanerView?.keyRegistered()
        if state.isComplete && autoQuitTimer == nil {
            beginAutoQuit()
        }
    }

    // MARK: 完成后自动退出

    private func beginAutoQuit() {
        autoQuitRemaining = Config.autoQuitDelay
        guard autoQuitRemaining > 0 else {
            NSApp.terminate(nil)
            return
        }
        cleanerView?.autoQuitRemaining = autoQuitRemaining
        let timer = Timer(timeInterval: 1, target: self, selector: #selector(autoQuitTick),
                          userInfo: nil, repeats: true)
        RunLoop.main.add(timer, forMode: .common)
        autoQuitTimer = timer
    }

    @objc private func autoQuitTick() {
        autoQuitRemaining -= 1
        cleanerView?.autoQuitRemaining = max(0, autoQuitRemaining)
        if autoQuitRemaining <= 0 {
            autoQuitTimer?.invalidate()
            NSApp.terminate(nil)   // applicationWillTerminate 会恢复键盘、鼠标和系统设置
        }
    }

    // MARK: 清洁模式

    private func startCleaning() {
        guard !isCleaning else { return }
        permissionTimer?.invalidate()
        permissionTimer = nil

        // 必须在拦截线程启动之前、在主线程完成
        SystemEventDecoder.calibrate()

        guard InputBlocker.shared.start() else {
            showTapFailure()
            return
        }
        isCleaning = true

        for (index, screen) in NSScreen.screens.enumerated() {
            let window = LockWindow(contentRect: screen.frame, styleMask: .borderless,
                                    backing: .buffered, defer: false)
            window.setFrame(screen.frame, display: false)
            window.level = .screenSaver
            window.backgroundColor = Palette.background
            window.isOpaque = true
            window.hasShadow = false
            window.isReleasedWhenClosed = false
            window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
            let contentFrame = NSRect(origin: .zero, size: screen.frame.size)
            if index == 0 {
                let view = CleanerView(frame: contentFrame, state: state)
                window.contentView = view
                cleanerView = view
            } else {
                window.contentView = SecondaryScreenView(frame: contentFrame)
            }
            window.orderFrontRegardless()
            lockWindows.append(window)
        }
        permissionWindow?.orderOut(nil)

        // 隐藏程序坞和菜单栏，禁用 ⌘Tab、强制退出窗口、注销/关机、隐藏应用
        NSApp.presentationOptions = [
            .hideDock, .hideMenuBar, .disableAppleMenu, .disableProcessSwitching,
            .disableForceQuit, .disableSessionTermination, .disableHideApplication,
        ]
        NSApp.activate(ignoringOtherApps: true)
        lockWindows.first?.makeKeyAndOrderFront(nil)

        // 鼠标固定在主屏幕中央
        pinCursor()
        let timer = Timer(timeInterval: 0.1, target: self, selector: #selector(pinCursor),
                          userInfo: nil, repeats: true)
        RunLoop.main.add(timer, forMode: .common)
        cursorTimer = timer

        // 清洁期间屏幕不自动变暗/休眠
        _ = IOPMAssertionCreateWithName("PreventUserIdleDisplaySleep" as CFString,
                                        IOPMAssertionLevel(255),
                                        "键盘清洁中" as CFString,
                                        &sleepAssertion)
    }

    private func stopCleaning() {
        InputBlocker.shared.stop()
        cursorTimer?.invalidate()
        cursorTimer = nil
        autoQuitTimer?.invalidate()
        CGAssociateMouseAndMouseCursorPosition(1)
        if sleepAssertion != 0 {
            IOPMAssertionRelease(sleepAssertion)
            sleepAssertion = 0
        }
        if isCleaning { NSApp.presentationOptions = [] }
        isCleaning = false
    }

    @objc private func pinCursor() {
        let bounds = CGDisplayBounds(CGMainDisplayID())
        CGWarpMouseCursorPosition(CGPoint(x: bounds.midX, y: bounds.midY))
        CGAssociateMouseAndMouseCursorPosition(0)
    }

    @objc private func reactivate() {
        if isCleaning { NSApp.activate(ignoringOtherApps: true) }
    }

    // MARK: 权限

    private func showPermissionWindow() {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 520, height: 380),
                              styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.title = "键盘清洁"
        window.isReleasedWhenClosed = false

        let title = NSTextField(labelWithString: "需要开启「辅助功能」权限")
        title.font = .systemFont(ofSize: 20, weight: .semibold)

        let body = NSTextField(wrappingLabelWithString:
            "键盘清洁需要拦截所有键盘、触控板和鼠标输入，才能让你放心擦拭。\n\n" +
            "请在「系统设置 → 隐私与安全性 → 辅助功能」中打开「键盘清洁」。" +
            "授权后会自动进入清洁模式，届时只有 ⌘ + Q 可以退出。\n\n" +
            "如果列表里的「键盘清洁」本来就是打开的：那是旧版本留下的记录，" +
            "每次重新编译或更新，系统都会把它当成新程序。请把开关关掉再打开；" +
            "还不行的话，选中它点「−」删除，然后退出并重新打开本程序。")
        body.font = .systemFont(ofSize: 13)
        body.textColor = .secondaryLabelColor
        body.preferredMaxLayoutWidth = 464

        let quit = NSButton(title: "退出", target: NSApp, action: #selector(NSApplication.terminate(_:)))
        let open = NSButton(title: "打开系统设置", target: self, action: #selector(openAccessibilitySettings))
        open.keyEquivalent = "\r"
        let buttons = NSStackView(views: [quit, open])
        buttons.orientation = .horizontal
        buttons.spacing = 10

        let stack = NSStackView(views: [title, body, buttons])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 16
        stack.edgeInsets = NSEdgeInsets(top: 26, left: 28, bottom: 22, right: 28)
        window.contentView = stack
        window.center()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        permissionWindow = window

        let timer = Timer(timeInterval: 1, target: self, selector: #selector(checkPermission),
                          userInfo: nil, repeats: true)
        RunLoop.main.add(timer, forMode: .common)
        permissionTimer = timer
    }

    @objc private func checkPermission() {
        if AXIsProcessTrusted() { startCleaning() }
    }

    @objc private func openAccessibilitySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    private func showTapFailure() {
        if !CGPreflightListenEventAccess() { _ = CGRequestListenEventAccess() }
        let alert = NSAlert()
        alert.alertStyle = .critical
        alert.messageText = "无法接管键盘输入"
        alert.informativeText =
            "系统没有允许本应用拦截输入。请退出后重新打开「键盘清洁」。\n\n" +
            "如果仍然不行：在「系统设置 → 隐私与安全性」的「辅助功能」和「输入监控」中，" +
            "先删除「键盘清洁」，再重新添加并打开。"
        alert.addButton(withTitle: "退出")
        NSApp.activate(ignoringOtherApps: true)
        alert.runModal()
        NSApp.terminate(nil)
    }

    private func installMenu() {
        let mainMenu = NSMenu()
        let appItem = NSMenuItem()
        mainMenu.addItem(appItem)
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "退出键盘清洁", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu
        NSApp.mainMenu = mainMenu
    }
}

@main
enum Main {
    @MainActor
    static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.regular)
        withExtendedLifetime(delegate) {
            app.run()
        }
    }
}
