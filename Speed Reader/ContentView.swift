// SPEED READER
// v2.0
// (c) Rodrigo Dauster, 2026
import SwiftUI
import UniformTypeIdentifiers
import PDFKit
import Combine
import AVFoundation

// MARK: - Global Enums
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

// MARK: - Speech Manager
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
        
        if let voice = preferredVoice {
            utterance.voice = voice
        }
        
        let baseRate: Float = 0.5
        let extraSpeed = Float(wpm - 300) / 1000.0
        utterance.rate = min(AVSpeechUtteranceMaximumSpeechRate, baseRate + extraSpeed)
        
        if synthesizer.isSpeaking {
            synthesizer.stopSpeaking(at: .immediate)
        }
        synthesizer.speak(utterance)
    }
    
    func stop() {
        synthesizer.stopSpeaking(at: .immediate)
    }
    
    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        DispatchQueue.main.async {
            self.onSentenceFinished?()
        }
    }
}

// MARK: - Main View
struct ContentView: View {
    // MARK: - State Variables
    @State private var allWords: [String] = [
        "Welcome.", "This", "prototype", "app", "offers", "a", "speed", "reader",
        "that", "implements", "both", "RSVP", "(Rapid", "Serial", "Visual", "Presentation)",
        "and", "teleprompter-style", "reading", "modes", "with", "voice", "over.",
        "This", "app", "was", "vibe-coded;", "it", "has", "only", "been", "tested", "on", "iOS", "26+,", "on", "an", "iPhone 17.",
        "So,", "apologies", "if", "you", "experience", "issues.",
        "If", "you", "have", "any", "suggestions,", "please",
        "message", "me", "on", "LinkedIn/rdauster."
    ]
    @State private var currentWordIndex: Double = 0.0
    @State private var fileName: String = "No File Selected"
    
    // Settings
    @State private var wpmSpeed: Int = 300
    @State private var isDarkMode: Bool = true
    @State private var isVoiceEnabled: Bool = false
    
    // Customization
    @State private var showSettings: Bool = false
    @State private var anchorColor: Color = .red
    @State private var selectedFontDesign: FontDesignWrapper = .courier
    @State private var selectedFontSize: FontSizeOption = .medium
    @State private var sentenceEnding: SentenceEndingOption = .fifty
    
    // Control State
    @State private var activelyReading: Bool = false {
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
    @State private var showingFileImporter = false
    @State private var showError: Bool = false
    @State private var errorMessage: String = ""
    
    // Audio Manager
    @StateObject private var speechManager = SpeechManager()
    
    // Timer State
    @State private var timerCancellable: AnyCancellable?
    @State private var lastUpdateTime: TimeInterval = 0
    
    // Colors
    var backgroundColor: Color { isDarkMode ? .black : .white }
    var primaryTextColor: Color { isDarkMode ? .white : .black }
    var secondaryGreyColor: Color { isDarkMode ? Color(white: 0.5) : Color.black.opacity(0.5) }

    var body: some View {
        NavigationStack {
            ZStack {
                backgroundColor.ignoresSafeArea()
                
                VStack(spacing: 0) {
                    
                    // MARK: Top Bar
                    HStack {
                        Spacer()
                        Button {
                            stopReading()
                            showSettings = true
                        } label: {
                            Image(systemName: "line.3.horizontal")
                                .font(.system(size: 24))
                                .foregroundColor(primaryTextColor)
                        }
                        .padding(.top, 50)
                        .padding(.trailing, 30)
                    }
                    
                    Spacer()
                    
                    // MARK: Reading Area
                    VStack {
                        if !allWords.isEmpty,
                           Int(currentWordIndex) < allWords.count {
                            
                            if isVoiceEnabled {
                                TeleprompterView(
                                    allWords: allWords,
                                    currentIndex: Int(currentWordIndex),
                                    textColor: primaryTextColor,
                                    fontDesign: selectedFontDesign.design,
                                    fontSizeOffset: selectedFontSize.offset
                                )
                            } else {
                                RSVPTextView(
                                    word: allWords[Int(currentWordIndex)],
                                    textColor: primaryTextColor,
                                    anchorColor: anchorColor,
                                    fontDesign: selectedFontDesign.design,
                                    fontSizeOffset: selectedFontSize.offset
                                )
                            }
                        } else {
                            Text("...")
                                .foregroundColor(primaryTextColor)
                        }
                    }
                    .frame(height: 350)
                    .onTapGesture {
                        handlePlayPause()
                    }
                    
                    Spacer()
                    
                    // MARK: Controls Dashboard
                    VStack(spacing: 25) {
                        
                        // Info & Progress
                        VStack(alignment: .leading, spacing: 12) {
                            Text(fileName)
                                .font(.system(size: 17, weight: .medium))
                                .foregroundColor(secondaryGreyColor)
                                .lineLimit(1)
                            
                            GeometryReader { geometry in
                                ZStack(alignment: .leading) {
                                    Capsule()
                                        .fill(secondaryGreyColor.opacity(0.5))
                                        .frame(height: 8)
                                    
                                    Capsule()
                                        .fill(isDarkMode ? Color.white : Color.black)
                                        .frame(width: calculateBarWidth(totalWidth: geometry.size.width), height: 8)
                                }
                                .gesture(DragGesture(minimumDistance: 0)
                                    .onChanged({ value in
                                        stopReading()
                                        let percentage = min(max(0, value.location.x / geometry.size.width), 1)
                                        currentWordIndex = Double(percentage) * Double(max(allWords.count - 1, 1))
                                    }))
                            }
                            .frame(height: 8)
                            
                            HStack {
                                Spacer()
                                Text(calculatePercentage())
                                    .font(.system(size: 17, weight: .medium, design: .monospaced))
                                    .foregroundColor(secondaryGreyColor)
                            }
                        }
                        .padding(.horizontal, 30)
                        
                        // Playback Controls
                        HStack(spacing: 50) {
                            Button(action: jumpToPreviousSentence) {
                                Image(systemName: "backward.fill")
                                    .font(.system(size: 28))
                                    .foregroundColor(primaryTextColor)
                            }
                            
                            Button(action: handlePlayPause) {
                                Image(systemName: activelyReading ? "pause.fill" : "play.fill")
                                    .font(.system(size: 44))
                                    .foregroundColor(primaryTextColor)
                            }
                            
                            Button(action: jumpToNextSentence) {
                                Image(systemName: "forward.fill")
                                    .font(.system(size: 28))
                                    .foregroundColor(primaryTextColor)
                            }
                        }
                        .buttonStyle(PlainButtonStyle())
                        .padding(.vertical, 10)
                        
                        // Speed Controls
                        HStack(spacing: 30) {
                            Button {
                                if wpmSpeed > 50 {
                                    wpmSpeed -= 50
                                    if activelyReading && isVoiceEnabled { speakCurrentSentence() }
                                }
                            } label: {
                                Image(systemName: "minus")
                                    .font(.system(size: 20, weight: .bold))
                                    .foregroundColor(primaryTextColor)
                            }
                            
                            Text("\(wpmSpeed) WPM")
                                .font(.system(size: 18, weight: .bold, design: .monospaced))
                                .foregroundColor(primaryTextColor)
                                .frame(minWidth: 100)
                            
                            Button {
                                if wpmSpeed < 1000 {
                                    wpmSpeed += 50
                                    if activelyReading && isVoiceEnabled { speakCurrentSentence() }
                                }
                            } label: {
                                Image(systemName: "plus")
                                    .font(.system(size: 20, weight: .bold))
                                    .foregroundColor(primaryTextColor)
                            }
                        }
                        .buttonStyle(PlainButtonStyle())
                        
                        // Toolbar
                        HStack {
                            Button(action: toggleVoice) {
                                Image(systemName: isVoiceEnabled ? "speaker.slash.fill" : "bubble.right.fill")
                                    .font(.system(size: 22))
                                    .foregroundColor(secondaryGreyColor)
                            }
                            .buttonStyle(PlainButtonStyle())
                            
                            Spacer()
                            
                            Button {
                                stopReading()
                                showingFileImporter = true
                            } label: {
                                Image(systemName: "square.and.arrow.up")
                                    .font(.system(size: 22))
                                    .foregroundColor(secondaryGreyColor)
                            }
                            .buttonStyle(PlainButtonStyle())
                            
                            Spacer()
                            
                            Button { isDarkMode.toggle() } label: {
                                Image(systemName: isDarkMode ? "sun.max.fill" : "moon.fill")
                                    .font(.system(size: 22))
                                    .foregroundColor(secondaryGreyColor)
                            }
                            .buttonStyle(PlainButtonStyle())
                        }
                        .padding(.horizontal, 40)
                        .padding(.top, 10)
                        .padding(.bottom, 20)
                    }
                    .background(backgroundColor)
                }
            }
            .navigationBarHidden(true)
            .navigationDestination(isPresented: $showSettings) {
                SettingsView(
                    anchorColor: $anchorColor,
                    fontDesign: $selectedFontDesign,
                    selectedFontSize: $selectedFontSize,
                    sentenceEnding: $sentenceEnding,
                    selectedVoiceId: $speechManager.currentVoiceId,
                    availableVoices: speechManager.availableVoices,
                    isDarkMode: isDarkMode
                )
            }
        }
        .fileImporter(
            isPresented: $showingFileImporter,
            allowedContentTypes: [UTType.plainText, UTType.pdf, UTType.text],
            allowsMultipleSelection: false
        ) { result in
            handleFileImport(result: result)
        }
        .alert(isPresented: $showError) {
            Alert(title: Text("Error"), message: Text(errorMessage), dismissButton: .default(Text("OK")))
        }
        .onAppear {
            lastUpdateTime = Date().timeIntervalSince1970
            speechManager.onSentenceFinished = {
                if activelyReading && isVoiceEnabled {
                    advanceToNextSentence()
                }
            }
        }
    }
    
    // MARK: - Logic & Helpers
    
    func startTimer() {
        stopTimer()
        lastUpdateTime = Date().timeIntervalSince1970
        timerCancellable = Timer.publish(every: 0.05, on: .main, in: .common)
            .autoconnect()
            .sink { _ in
                handleTimerTick()
            }
    }
    
    func stopTimer() {
        timerCancellable?.cancel()
        timerCancellable = nil
    }
    
    func handleTimerTick() {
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
            if currentIndexInt < allWords.count - 1 {
                currentWordIndex += 1
                lastUpdateTime = now
            } else {
                stopReading()
                currentWordIndex = 0
            }
        }
    }
    
    func handlePlayPause() {
        activelyReading.toggle()
    }
    
    func stopReading() {
        activelyReading = false
        speechManager.stop()
    }
    
    func startSpeaking() {
        #if os(iOS)
        do {
            try AVAudioSession.sharedInstance().setCategory(.playback, mode: .spokenAudio)
            try AVAudioSession.sharedInstance().setActive(true)
        } catch {
            print("Audio session error: \(error)")
        }
        #endif
        speakCurrentSentence()
    }
    
    func stopSpeaking() {
        speechManager.stop()
        #if os(iOS)
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        #endif
    }
    
    func toggleVoice() {
        isVoiceEnabled.toggle()
        stopReading()
    }
    
    func speakCurrentSentence() {
        let currentIndexInt = Int(currentWordIndex)
        guard currentIndexInt < allWords.count else { return }
        let sentence = getRestOfSentence(from: currentIndexInt)
        speechManager.speak(text: sentence, wpm: wpmSpeed)
    }
    
    func advanceToNextSentence() {
        let currentIndexInt = Int(currentWordIndex)
        var i = currentIndexInt
        while i < allWords.count {
            if isEndingPunctuation(allWords[i]) {
                i += 1
                break
            }
            i += 1
        }
        if i < allWords.count {
            currentWordIndex = Double(i)
            speakCurrentSentence()
        } else {
            stopReading()
            currentWordIndex = 0
        }
    }
    
    func calculateBarWidth(totalWidth: CGFloat) -> CGFloat {
        if allWords.isEmpty { return 0 }
        let progress = currentWordIndex / Double(max(allWords.count - 1, 1))
        return totalWidth * CGFloat(progress)
    }
    
    func calculatePercentage() -> String {
        if allWords.isEmpty { return "0%" }
        let progress = Double(currentWordIndex + 1) / Double(allWords.count)
        return "\(Int(progress * 100))%"
    }
    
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
    
    func jumpToPreviousSentence() {
        stopReading()
        let currentIndexInt = Int(currentWordIndex)
        if currentIndexInt <= 0 { return }
        var i = currentIndexInt - 2
        while i >= 0 {
            if isEndingPunctuation(allWords[i]) {
                currentWordIndex = Double(i + 1)
                lastUpdateTime = Date().timeIntervalSince1970
                return
            }
            i -= 1
        }
        currentWordIndex = 0
        lastUpdateTime = Date().timeIntervalSince1970
    }
    
    func jumpToNextSentence() {
        stopReading()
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
    }
    
    func handleFileImport(result: Result<[URL], Error>) {
        do {
            guard let selectedFile: URL = try result.get().first else { return }
            if selectedFile.startAccessingSecurityScopedResource() {
                defer { selectedFile.stopAccessingSecurityScopedResource() }
                
                var fileContent = ""
                let name = selectedFile.lastPathComponent
                
                if selectedFile.pathExtension.lowercased() == "pdf" {
                    if let pdfDocument = PDFDocument(url: selectedFile) {
                        for i in 0 ..< pdfDocument.pageCount {
                            fileContent += (pdfDocument.page(at: i)?.string ?? "") + " "
                        }
                    }
                } else {
                    if let content = try? String(contentsOf: selectedFile, encoding: .utf8) {
                        fileContent = content
                    } else if let content = try? String(contentsOf: selectedFile, encoding: .ascii) {
                        fileContent = content
                    } else if let content = try? String(contentsOf: selectedFile, encoding: .isoLatin1) {
                        fileContent = content
                    } else {
                        throw NSError(domain: "App", code: 1, userInfo: [NSLocalizedDescriptionKey: "Unknown Text Encoding"])
                    }
                }
                
                let finalContent = fileContent
                DispatchQueue.main.async {
                    self.processContent(finalContent, name: name)
                }
            }
        } catch {
            self.errorMessage = error.localizedDescription
            self.showError = true
        }
    }
    
    func processContent(_ content: String, name: String) {
        let cleaned = content.replacingOccurrences(of: "\n", with: " ")
        let words = cleaned.components(separatedBy: .whitespacesAndNewlines).filter { !$0.isEmpty }
        if words.isEmpty {
            self.errorMessage = "No text found."
            self.showError = true
            return
        }
        self.stopReading()
        self.allWords = words
        self.currentWordIndex = 0
        self.fileName = name
    }
}

// MARK: - Settings View
struct SettingsView: View {
    @Binding var anchorColor: Color
    @Binding var fontDesign: FontDesignWrapper
    @Binding var selectedFontSize: FontSizeOption
    @Binding var sentenceEnding: SentenceEndingOption
    @Binding var selectedVoiceId: String
    var availableVoices: [AVSpeechSynthesisVoice]
    var isDarkMode: Bool
    
    var body: some View {
        // FIXED: Removed NavigationView wrapper. The Form now sits directly in the pushed stack.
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

// MARK: - Teleprompter View
struct TeleprompterView: View {
    let allWords: [String]
    let currentIndex: Int
    let textColor: Color
    let fontDesign: Font.Design
    let fontSizeOffset: CGFloat
    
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
    
    // FIX: Self-contained logic so we don't pass functions around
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
    
    func isEndingPunctuation(_ word: String) -> Bool {
        return word.hasSuffix(".") || word.hasSuffix("!") || word.hasSuffix("?")
    }
}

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
