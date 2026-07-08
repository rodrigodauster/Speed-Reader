import SwiftUI
import UniformTypeIdentifiers
import PDFKit
import Combine
import AVFoundation

// MARK: - FILE: Enums.swift
enum FontDesignWrapper: String, CaseIterable, Identifiable {
    case courier = "Courier"
    case sansSerif = "Sans Serif"
    var id: String { self.rawValue }
    var design: Font.Design { self == .courier ? .monospaced : .default }
}

enum FontSizeOption: String, CaseIterable, Identifiable {
    case small = "Small"
    case medium = "Medium"
    case large = "Large"
    var id: String { self.rawValue }
    var offset: CGFloat {
        switch self {
        case .small: return -2
        case .medium: return 0
        case .large: return 2
        }
    }
}

enum SentenceEndingOption: String, CaseIterable, Identifiable {
    case twentyFive = "25% WPM"
    case fifty = "50% WPM"
    case oneHundred = "100% WPM"
    var id: String { self.rawValue }
    var multiplier: Double {
        switch self {
        case .twentyFive: return 4.0
        case .fifty: return 2.0
        case .oneHundred: return 1.0
        }
    }
}

// MARK: - FILE: SpeechManager.swift
@MainActor // FIX: Ensures this runs safely on the UI thread
class SpeechManager: NSObject, ObservableObject, AVSpeechSynthesizerDelegate {
    private let synthesizer = AVSpeechSynthesizer()
    var onSentenceFinished: (() -> Void)?
    
    @Published var availableVoices: [AVSpeechSynthesisVoice] = []
    @Published var currentVoiceId: String = "" {
        didSet {
            if let voice = availableVoices.first(where: { $0.identifier == currentVoiceId }) {
                preferredVoice = voice
            }
        }
    }
    
    var preferredVoice: AVSpeechSynthesisVoice?
    
    override init() {
        super.init()
        synthesizer.delegate = self
        
        #if os(iOS)
        do {
            try AVAudioSession.sharedInstance().setCategory(.playback, mode: .spokenAudio)
            try AVAudioSession.sharedInstance().setActive(true)
        } catch {
            print("Audio session error: \(error)")
        }
        #endif
        
        loadVoices()
    }
    
    func loadVoices() {
        let voices = AVSpeechSynthesisVoice.speechVoices()
        let englishVoices = voices.filter { $0.language.starts(with: "en") }
        
        self.availableVoices = englishVoices.sorted {
            if $0.quality == .enhanced && $1.quality != .enhanced { return true }
            return $0.name < $1.name
        }
        
        let defaultVoice = englishVoices.first(where: { $0.gender == .female && $0.quality == .enhanced })
                           ?? englishVoices.first(where: { $0.gender == .female })
                           ?? AVSpeechSynthesisVoice(language: "en-US")
        
        if let defaultVoice = defaultVoice {
            self.preferredVoice = defaultVoice
            self.currentVoiceId = defaultVoice.identifier
        }
    }
    
    func speak(text: String, wpm: Int) {
        let utterance = AVSpeechUtterance(string: text)
        if let voice = preferredVoice { utterance.voice = voice }
        
        let baseRate: Float = 0.5
        let extraSpeed = Float(wpm - 300) / 1000.0
        utterance.rate = min(AVSpeechUtteranceMaximumSpeechRate, baseRate + extraSpeed)
        
        if synthesizer.isSpeaking { synthesizer.stopSpeaking(at: .immediate) }
        synthesizer.speak(utterance)
    }
    
    func stop() {
        synthesizer.stopSpeaking(at: .immediate)
    }
    
    // Delegate must be non-isolated to accept system calls from background threads
    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        // Hop back to the Main Thread to update the UI
        Task { @MainActor in
            self.onSentenceFinished?()
        }
    }
}

// MARK: - FILE: SpeedReaderViewModel.swift
@MainActor // FIX: Ensures this runs safely on the UI thread
class SpeedReaderViewModel: NSObject, ObservableObject, AVSpeechSynthesizerDelegate {
    @Published var allWords: [String] = [
        "Welcome.", "This", "prototype", "app", "offers", "a", "speed", "reader",
        "that", "implements", "both", "RSVP", "and", "teleprompter-style", "modes.",
        "Use", "the", "clipboard", "icon", "to", "paste", "text."
    ]
    @Published var currentWordIndex: Double = 0.0
    @Published var fileName: String = "No File Selected"
    
    @Published var wpmSpeed: Int = 300
    @Published var isDarkMode: Bool = true
    @Published var isVoiceEnabled: Bool = false
    
    @Published var anchorColor: Color = .red
    @Published var fontDesign: FontDesignWrapper = .courier
    @Published var fontSizeOption: FontSizeOption = .medium
    @Published var sentenceEnding: SentenceEndingOption = .fifty
    
    @Published var activelyReading: Bool = false {
        didSet {
            if activelyReading {
                startTimer()
                if isVoiceEnabled { startSpeaking() }
            } else {
                stopTimer()
                stopSpeaking()
            }
        }
    }
    @Published var showError: Bool = false
    @Published var errorMessage: String = ""
    
    private let speechSynthesizer = AVSpeechSynthesizer()
    private var timerCancellable: AnyCancellable?
    private var lastUpdateTime: TimeInterval = 0
    
    // Timer
    private func startTimer() {
        stopTimer()
        lastUpdateTime = Date().timeIntervalSince1970
        timerCancellable = Timer.publish(every: 0.05, on: .main, in: .common)
            .autoconnect()
            .sink { [weak self] _ in self?.handleTimerTick() }
    }
    
    private func stopTimer() {
        timerCancellable?.cancel()
        timerCancellable = nil
    }
    
    private func handleTimerTick() {
        if isVoiceEnabled { return }
        
        let now = Date().timeIntervalSince1970
        let currentIndexInt = Int(currentWordIndex)
        var requiredDuration = 60.0 / Double(wpmSpeed)
        
        if currentIndexInt < allWords.count {
            let currentWord = allWords[currentIndexInt]
            if isEndingPunctuation(currentWord) {
                requiredDuration *= sentenceEnding.multiplier
            }
        }
        
        if now - lastUpdateTime >= requiredDuration {
            advanceWord()
            lastUpdateTime = now
        }
    }
    
    private func advanceWord() {
        if Int(currentWordIndex) < allWords.count - 1 {
            currentWordIndex += 1
        } else {
            activelyReading = false
            currentWordIndex = 0
        }
    }
    
    // Audio Helpers
    func speakCurrentSentence(with manager: SpeechManager) {
        let currentIndexInt = Int(currentWordIndex)
        guard currentIndexInt < allWords.count else { return }
        let sentence = getRestOfSentence(from: currentIndexInt)
        manager.speak(text: sentence, wpm: wpmSpeed)
    }
    
    private func startSpeaking() { }
    private func stopSpeaking() { }
    
    // Logic
    func jumpToPreviousSentence(speechManager: SpeechManager) {
        let currentIndexInt = Int(currentWordIndex)
        if currentIndexInt <= 0 { return }
        var i = currentIndexInt - 2
        while i >= 0 {
            if isEndingPunctuation(allWords[i]) {
                currentWordIndex = Double(i + 1)
                lastUpdateTime = Date().timeIntervalSince1970
                if activelyReading && isVoiceEnabled { speakCurrentSentence(with: speechManager) }
                return
            }
            i -= 1
        }
        currentWordIndex = 0
        lastUpdateTime = Date().timeIntervalSince1970
        if activelyReading && isVoiceEnabled { speakCurrentSentence(with: speechManager) }
    }
    
    func jumpToNextSentence(speechManager: SpeechManager) {
        let currentIndexInt = Int(currentWordIndex)
        if currentIndexInt >= allWords.count - 1 { return }
        var i = currentIndexInt
        while i < allWords.count - 1 {
            if isEndingPunctuation(allWords[i]) {
                currentWordIndex = Double(i + 1)
                lastUpdateTime = Date().timeIntervalSince1970
                return
            }
            i += 1
        }
        if i >= allWords.count - 1 {
            activelyReading = false
            currentWordIndex = 0
        }
    }
    
    func advanceToNextSentence(speechManager: SpeechManager) {
        let currentIndexInt = Int(currentWordIndex)
        var i = currentIndexInt
        while i < allWords.count {
            if isEndingPunctuation(allWords[i]) { i += 1; break }
            i += 1
        }
        if i < allWords.count {
            currentWordIndex = Double(i)
            speakCurrentSentence(with: speechManager)
        } else {
            activelyReading = false
            speechManager.stop()
            currentWordIndex = 0
        }
    }
    
    // File/Text
    func processPastedText(_ text: String) {
        processContent(text, name: "Pasted Text")
    }
    
    func processFile(url: URL) {
        if url.startAccessingSecurityScopedResource() {
            defer { url.stopAccessingSecurityScopedResource() }
            var content = ""
            if url.pathExtension.lowercased() == "pdf" {
                if let pdf = PDFDocument(url: url) {
                    for i in 0..<pdf.pageCount {
                        content += (pdf.page(at: i)?.string ?? "") + " "
                    }
                }
            } else {
                content = (try? String(contentsOf: url, encoding: .utf8)) ??
                          (try? String(contentsOf: url, encoding: .ascii)) ??
                          (try? String(contentsOf: url, encoding: .isoLatin1)) ?? ""
            }
            if content.isEmpty {
                errorMessage = "Could not read text."; showError = true; return
            }
            processContent(content, name: url.lastPathComponent)
        } else {
            errorMessage = "Permission denied."; showError = true
        }
    }
    
    private func processContent(_ content: String, name: String) {
        let cleaned = content.replacingOccurrences(of: "\n", with: " ")
        let words = cleaned.components(separatedBy: .whitespacesAndNewlines).filter { !$0.isEmpty }
        DispatchQueue.main.async {
            self.activelyReading = false
            self.allWords = words
            self.currentWordIndex = 0
            self.fileName = name
        }
    }
    
    // Helpers
    func isEndingPunctuation(_ word: String) -> Bool {
        return word.hasSuffix(".") || word.hasSuffix("!") || word.hasSuffix("?")
    }
    
    func getRestOfSentence(from index: Int) -> String {
        var result = ""
        var i = index
        while i < allWords.count {
            let word = allWords[i]
            result += word + " "
            if isEndingPunctuation(word) { break }
            i += 1
        }
        return result
    }
    
    func calculatePercentage() -> String {
        if allWords.isEmpty { return "0%" }
        let progress = Double(currentWordIndex + 1) / Double(allWords.count)
        return "\(Int(progress * 100))%"
    }
    
    func calculateBarWidth(totalWidth: CGFloat) -> CGFloat {
        if allWords.isEmpty { return 0 }
        let progress = currentWordIndex / Double(max(allWords.count - 1, 1))
        return totalWidth * CGFloat(progress)
    }
}

// MARK: - FILE: ContentView.swift
struct ContentView: View {
    @StateObject private var viewModel = SpeedReaderViewModel()
    @StateObject private var speechManager = SpeechManager()
    
    @State private var showingFileImporter = false
    @State private var showingPasteSheet = false
    @State private var showingSettings = false
    
    var backgroundColor: Color { viewModel.isDarkMode ? .black : .white }
    var primaryTextColor: Color { viewModel.isDarkMode ? .white : .black }
    var secondaryGreyColor: Color { viewModel.isDarkMode ? Color(white: 0.5) : Color.black.opacity(0.5) }

    var body: some View {
        NavigationStack {
            ZStack {
                backgroundColor.ignoresSafeArea()
                
                VStack(spacing: 0) {
                    // Top Bar
                    HStack {
                        Spacer()
                        Button {
                            stopReading()
                            showingSettings = true
                        } label: {
                            Image(systemName: "line.3.horizontal")
                                .font(.system(size: 24))
                                .foregroundColor(primaryTextColor)
                        }
                        .padding(.top, 50)
                        .padding(.trailing, 30)
                    }
                    Spacer()
                    
                    // Reading Area
                    VStack {
                        if !viewModel.allWords.isEmpty,
                           Int(viewModel.currentWordIndex) < viewModel.allWords.count {
                            if viewModel.isVoiceEnabled {
                                TeleprompterView(
                                    allWords: viewModel.allWords,
                                    currentIndex: Int(viewModel.currentWordIndex),
                                    textColor: primaryTextColor,
                                    fontDesign: viewModel.fontDesign.design,
                                    fontSizeOffset: viewModel.fontSizeOption.offset,
                                    isEndingPunctuation: viewModel.isEndingPunctuation
                                )
                            } else {
                                RSVPTextView(
                                    word: viewModel.allWords[Int(viewModel.currentWordIndex)],
                                    textColor: primaryTextColor,
                                    anchorColor: viewModel.anchorColor,
                                    fontDesign: viewModel.fontDesign.design,
                                    fontSizeOffset: viewModel.fontSizeOption.offset
                                )
                            }
                        } else {
                            Text("...")
                                .foregroundColor(primaryTextColor)
                        }
                    }
                    .frame(height: 350)
                    .onTapGesture { handlePlayPause() }
                    Spacer()
                    
                    // Controls
                    VStack(spacing: 25) {
                        // Info
                        VStack(alignment: .leading, spacing: 12) {
                            Text(viewModel.fileName)
                                .font(.system(size: 17, weight: .medium))
                                .foregroundColor(secondaryGreyColor)
                                .lineLimit(1)
                            
                            GeometryReader { geometry in
                                ZStack(alignment: .leading) {
                                    Capsule().fill(secondaryGreyColor.opacity(0.5)).frame(height: 8)
                                    Capsule().fill(viewModel.isDarkMode ? Color.white : Color.black)
                                        .frame(width: viewModel.calculateBarWidth(totalWidth: geometry.size.width), height: 8)
                                }
                                .gesture(DragGesture(minimumDistance: 0)
                                    .onChanged({ value in
                                        stopReading()
                                        let percentage = min(max(0, value.location.x / geometry.size.width), 1)
                                        viewModel.currentWordIndex = Double(percentage) * Double(max(viewModel.allWords.count - 1, 1))
                                    }))
                            }
                            .frame(height: 8)
                            
                            HStack {
                                Spacer()
                                Text(viewModel.calculatePercentage())
                                    .font(.system(size: 17, weight: .medium, design: .monospaced))
                                    .foregroundColor(secondaryGreyColor)
                            }
                        }
                        .padding(.horizontal, 30)
                        
                        // Playback
                        HStack(spacing: 50) {
                            Button(action: { viewModel.jumpToPreviousSentence(speechManager: speechManager) }) {
                                Image(systemName: "backward.fill").font(.system(size: 28)).foregroundColor(primaryTextColor)
                            }
                            Button(action: handlePlayPause) {
                                Image(systemName: viewModel.activelyReading ? "pause.fill" : "play.fill").font(.system(size: 44)).foregroundColor(primaryTextColor)
                            }
                            Button(action: { viewModel.jumpToNextSentence(speechManager: speechManager) }) {
                                Image(systemName: "forward.fill").font(.system(size: 28)).foregroundColor(primaryTextColor)
                            }
                        }
                        .buttonStyle(PlainButtonStyle())
                        
                        // Speed
                        HStack(spacing: 30) {
                            Button {
                                if viewModel.wpmSpeed > 50 {
                                    viewModel.wpmSpeed -= 50
                                    if viewModel.activelyReading && viewModel.isVoiceEnabled { viewModel.speakCurrentSentence(with: speechManager) }
                                }
                            } label: { Image(systemName: "minus").font(.system(size: 20, weight: .bold)).foregroundColor(primaryTextColor) }
                            Text("\(viewModel.wpmSpeed) WPM").font(.system(size: 18, weight: .bold, design: .monospaced)).foregroundColor(primaryTextColor).frame(minWidth: 100)
                            Button {
                                if viewModel.wpmSpeed < 1000 {
                                    viewModel.wpmSpeed += 50
                                    if viewModel.activelyReading && viewModel.isVoiceEnabled { viewModel.speakCurrentSentence(with: speechManager) }
                                }
                            } label: { Image(systemName: "plus").font(.system(size: 20, weight: .bold)).foregroundColor(primaryTextColor) }
                        }
                        .buttonStyle(PlainButtonStyle())
                        
                        // Toolbar
                        HStack {
                            Button(action: toggleVoice) {
                                Image(systemName: viewModel.isVoiceEnabled ? "speaker.slash.fill" : "bubble.right.fill").font(.system(size: 22)).foregroundColor(secondaryGreyColor)
                            }
                            Spacer()
                            Button {
                                stopReading()
                                showingPasteSheet = true
                            } label: {
                                Image(systemName: "doc.on.clipboard").font(.system(size: 22)).foregroundColor(secondaryGreyColor)
                            }
                            Spacer()
                            Button {
                                stopReading()
                                showingFileImporter = true
                            } label: {
                                Image(systemName: "square.and.arrow.up").font(.system(size: 22)).foregroundColor(secondaryGreyColor)
                            }
                            Spacer()
                            Button { viewModel.isDarkMode.toggle() } label: {
                                Image(systemName: viewModel.isDarkMode ? "sun.max.fill" : "moon.fill").font(.system(size: 22)).foregroundColor(secondaryGreyColor)
                            }
                        }
                        .buttonStyle(PlainButtonStyle())
                        .padding(.horizontal, 40)
                        .padding(.top, 10)
                        .padding(.bottom, 20)
                    }
                    .background(backgroundColor)
                }
            }
            .navigationBarHidden(true)
            .navigationDestination(isPresented: $showingSettings) {
                SettingsView(
                    anchorColor: $viewModel.anchorColor,
                    fontDesign: $viewModel.fontDesign,
                    selectedFontSize: $viewModel.fontSizeOption,
                    sentenceEnding: $viewModel.sentenceEnding,
                    selectedVoiceId: $speechManager.currentVoiceId,
                    availableVoices: speechManager.availableVoices,
                    isDarkMode: viewModel.isDarkMode
                )
            }
            // FIXED: Modifiers moved inside NavigationStack for correct context
            .sheet(isPresented: $showingPasteSheet) {
                TextPasteView(viewModel: viewModel)
            }
            .fileImporter(isPresented: $showingFileImporter, allowedContentTypes: [UTType.plainText, UTType.pdf, UTType.text], allowsMultipleSelection: false) { result in
                if let url = try? result.get().first { viewModel.processFile(url: url) }
            }
            .alert(isPresented: $viewModel.showError) {
                Alert(title: Text("Error"), message: Text(viewModel.errorMessage), dismissButton: .default(Text("OK")))
            }
        }
        .onAppear {
            speechManager.onSentenceFinished = {
                if viewModel.activelyReading && viewModel.isVoiceEnabled {
                    viewModel.advanceToNextSentence(speechManager: speechManager)
                }
            }
        }
    }
    
    // Functions
    func handlePlayPause() {
        viewModel.activelyReading.toggle()
        if viewModel.activelyReading {
            if viewModel.isVoiceEnabled { viewModel.speakCurrentSentence(with: speechManager) }
        } else {
            speechManager.stop()
        }
    }
    
    func stopReading() {
        viewModel.activelyReading = false
        speechManager.stop()
    }
    
    func toggleVoice() {
        viewModel.isVoiceEnabled.toggle()
        stopReading()
    }
}

// MARK: - FILE: TextPasteView.swift
struct TextPasteView: View {
    @ObservedObject var viewModel: SpeedReaderViewModel
    @Environment(\.dismiss) var dismiss
    @State private var text: String = ""

    var body: some View {
        NavigationStack {
            VStack {
                TextEditor(text: $text)
                    .padding()
                    .border(Color.gray.opacity(0.2))
                    .font(.body)
                    .foregroundColor(Color.primary)
                    .background(Color(UIColor.systemBackground))
                
                Button("Read") {
                    viewModel.processPastedText(text)
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .padding()
                .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            .navigationTitle("Paste Text")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
    }
}

// MARK: - FILE: SettingsView.swift
struct SettingsView: View {
    @Binding var anchorColor: Color
    @Binding var fontDesign: FontDesignWrapper
    @Binding var selectedFontSize: FontSizeOption
    @Binding var sentenceEnding: SentenceEndingOption
    @Binding var selectedVoiceId: String
    var availableVoices: [AVSpeechSynthesisVoice]
    var isDarkMode: Bool
    
    var body: some View {
        Form {
            Section(header: Text("Text")) {
                VStack(alignment: .leading) {
                    Text("Font").font(.caption).foregroundColor(Color.primary)
                    Picker("Font", selection: $fontDesign) {
                        ForEach(FontDesignWrapper.allCases) { design in Text(design.rawValue).tag(design) }
                    }.pickerStyle(SegmentedPickerStyle())
                }
                VStack(alignment: .leading) {
                    Text("Font Size").font(.caption).foregroundColor(Color.primary)
                    Picker("Text Size", selection: $selectedFontSize) {
                        ForEach(FontSizeOption.allCases) { size in Text(size.rawValue).tag(size) }
                    }.pickerStyle(SegmentedPickerStyle())
                }
                VStack(alignment: .leading) {
                    Text("Anchor Color").font(.caption).foregroundColor(Color.primary)
                    HStack { colorButton(.red); colorButton(.blue); colorButton(.green) }
                }
            }
            Section(header: Text("Sentence Ending")) {
                Picker("Wait Duration", selection: $sentenceEnding) {
                    ForEach(SentenceEndingOption.allCases) { option in Text(option.rawValue).tag(option) }
                }.pickerStyle(SegmentedPickerStyle())
            }
            Section(header: Text("Audio")) {
                Picker("Reader Voice", selection: $selectedVoiceId) {
                    ForEach(availableVoices, id: \.identifier) { voice in Text("\(voice.name) (\(voice.language))").tag(voice.identifier) }
                }
            }
            Section {
                HStack { Spacer(); Text("(c) Rodrigo Dauster, 2026").font(.caption).foregroundColor(Color.primary); Spacer() }
            }
        }
        .navigationTitle("Settings")
        .preferredColorScheme(isDarkMode ? .dark : .light)
    }
    
    func colorButton(_ color: Color) -> some View {
        Circle().fill(color).frame(width: 30, height: 30)
            .overlay(Circle().stroke(Color.primary, lineWidth: anchorColor == color ? 2 : 0))
            .onTapGesture { anchorColor = color }
            .padding(5)
    }
}

// MARK: - FILE: TeleprompterView.swift
struct TeleprompterView: View {
    let allWords: [String]
    let currentIndex: Int
    let textColor: Color
    let fontDesign: Font.Design
    let fontSizeOffset: CGFloat
    let isEndingPunctuation: (String) -> Bool
    
    var body: some View {
        let range = getSentenceRange(centerIndex: currentIndex)
        let sentenceWords = Array(allWords[range.start...range.end])
        
        Text(sentenceWords.joined(separator: " "))
            .font(.system(size: 28 + fontSizeOffset, weight: .medium, design: fontDesign))
            .foregroundColor(textColor)
            .lineSpacing(8)
            .multilineTextAlignment(.center)
            .padding(.horizontal, 20)
            .animation(.easeInOut, value: range.start)
    }
    
    func getSentenceRange(centerIndex: Int) -> (start: Int, end: Int) {
        var start = centerIndex
        while start > 0 {
            if isEndingPunctuation(allWords[start - 1]) { break }
            start -= 1
        }
        var end = centerIndex
        while end < allWords.count - 1 {
            if isEndingPunctuation(allWords[end]) { break }
            end += 1
        }
        return (start: start, end: end)
    }
}

// MARK: - FILE: RSVPTextView.swift
struct RSVPTextView: View {
    let word: String
    let textColor: Color
    let anchorColor: Color
    let fontDesign: Font.Design
    let fontSizeOffset: CGFloat
    
    let totalSlots = 21
    let centerSlotIndex = 10
    let fixedFontSize: CGFloat = 32
    let monospaceWidth: CGFloat = 20
    
    var characters: [String] { word.map { String($0) } }
    
    var body: some View {
        HStack(spacing: 0) {
            ForEach(0..<totalSlots, id: \.self) { slotIndex in
                Text(getCharacterForSlot(slotIndex))
                    .font(.system(size: fixedFontSize + fontSizeOffset, weight: .medium, design: fontDesign))
                    .frame(width: monospaceWidth + (fontSizeOffset * 0.5), alignment: .center)
                    .foregroundColor(slotIndex == centerSlotIndex ? anchorColor : textColor)
            }
        }
        .clipped()
        .id(word)
    }
    
    func getCharacterForSlot(_ slotIndex: Int) -> String {
        let chars = characters
        let wordLength = chars.count
        if wordLength == 0 { return " " }
        let wordCenterIndex = (wordLength - 1) / 2
        let targetWordIndex = wordCenterIndex + (slotIndex - centerSlotIndex)
        
        if targetWordIndex >= 0 && targetWordIndex < wordLength {
            return chars[targetWordIndex]
        }
        return " "
    }
}

struct ContentView_Previews: PreviewProvider {
    static var previews: some View {
        ContentView()
    }
}
