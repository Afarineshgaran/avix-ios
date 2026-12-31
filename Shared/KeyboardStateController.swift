import Foundation

struct KeyboardUiState: Equatable {
    var language: KeyboardLanguage = .persian
    var panel: KeyboardPanel = .letters
    var shiftState: ShiftState = .off
    var previousNonVoicePanel: KeyboardPanel = .letters
}

enum KeyboardInputHint: Equatable {
    case normal
    case numeric
    case emailOrURL
}

/// Pure Swift state machine for Avix's bilingual Samsung-style keyboard.
final class KeyboardStateController {
    private(set) var state: KeyboardUiState
    private var lastShiftTapMs: Int64 = 0
    static let doubleTapWindowMs: Int64 = 350

    init(initialLanguage: KeyboardLanguage = .persian) {
        self.state = KeyboardUiState(language: initialLanguage)
    }

    @discardableResult
    func onInputStarted(hint: KeyboardInputHint, savedLanguage: KeyboardLanguage) -> KeyboardUiState {
        switch hint {
        case .numeric:
            state = KeyboardUiState(
                language: savedLanguage,
                panel: .numbers,
                shiftState: .off,
                previousNonVoicePanel: .numbers
            )
        case .emailOrURL:
            state = KeyboardUiState(
                language: .english,
                panel: .letters,
                shiftState: .off,
                previousNonVoicePanel: .letters
            )
        case .normal:
            state = KeyboardUiState(
                language: savedLanguage,
                panel: .letters,
                shiftState: .off,
                previousNonVoicePanel: .letters
            )
        }
        return state
    }

    @discardableResult
    func toggleLanguage() -> KeyboardLanguage {
        let nextLang: KeyboardLanguage = state.language == .persian ? .english : .persian
        let nextPanel: KeyboardPanel = state.panel == .voice ? .letters : state.panel
        state = KeyboardUiState(
            language: nextLang,
            panel: nextPanel,
            shiftState: .off,
            previousNonVoicePanel: nextPanel == .voice ? state.previousNonVoicePanel : nextPanel
        )
        return nextLang
    }

    @discardableResult
    func onShiftTapped(nowMs: Int64) -> KeyboardUiState {
        let delta = nowMs - lastShiftTapMs
        let isDoubleTap = delta > 0 && delta <= Self.doubleTapWindowMs
        lastShiftTapMs = nowMs

        switch state.shiftState {
        case .off:
            state.shiftState = .once
        case .once:
            state.shiftState = isDoubleTap ? .locked : .off
        case .locked:
            state.shiftState = .off
        }
        return state
    }

    @discardableResult
    func onCharacterCommitted() -> KeyboardUiState {
        if state.shiftState == .once {
            state.shiftState = .off
        }
        return state
    }

    @discardableResult
    func toggleSymbols() -> KeyboardUiState {
        let nextPanel: KeyboardPanel = switch state.panel {
        case .letters, .numbers, .voice: .symbols1
        case .symbols1, .symbols2: .letters
        }
        state.panel = nextPanel
        state.shiftState = .off
        state.previousNonVoicePanel = nextPanel
        return state
    }

    @discardableResult
    func toggleSymbolsPage() -> KeyboardUiState {
        let nextPanel: KeyboardPanel = state.panel == .symbols1 ? .symbols2 : .symbols1
        state.panel = nextPanel
        state.previousNonVoicePanel = nextPanel
        return state
    }

    @discardableResult
    func backToLetters() -> KeyboardUiState {
        state.panel = .letters
        state.shiftState = .off
        state.previousNonVoicePanel = .letters
        return state
    }

    @discardableResult
    func enterVoiceMode() -> KeyboardUiState {
        if state.panel != .voice {
            state.previousNonVoicePanel = state.panel
            state.panel = .voice
        }
        return state
    }

    @discardableResult
    func exitVoiceMode() -> KeyboardUiState {
        if state.panel == .voice {
            state.panel = state.previousNonVoicePanel == .voice ? .letters : state.previousNonVoicePanel
        }
        return state
    }

    @discardableResult
    func setShiftOnceIfAutoCap() -> KeyboardUiState {
        if state.language == .english && state.panel == .letters && state.shiftState == .off {
            state.shiftState = .once
        }
        return state
    }

    static let doubleSpaceWindowMs: Int64 = 450

    /// Returns true when English Shift should auto-capitalize at start of field or after sentence end.
    static func shouldAutoCapitalize(beforeCursor: String, language: KeyboardLanguage) -> Bool {
        guard language == .english else { return false }
        let trimmed = beforeCursor.trimmingCharacters(in: CharacterSet(charactersIn: " \t"))
        guard let last = trimmed.last else { return true }
        return last == "." || last == "!" || last == "?" || last == "\n"
    }

    /// Returns true when a rapid second Space tap after a word should become ". ".
    static func shouldInsertDoubleSpacePeriod(beforeCursor: String, timeDeltaMs: Int64, enabled: Bool) -> Bool {
        guard enabled, timeDeltaMs > 0, timeDeltaMs <= doubleSpaceWindowMs else { return false }
        guard beforeCursor.hasSuffix(" ") else { return false }
        let withoutTrailingSpace = beforeCursor.dropLast()
        guard let prevChar = withoutTrailingSpace.last else { return false }
        return prevChar.isLetter || prevChar.isNumber
    }
}
