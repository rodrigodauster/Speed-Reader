// SPEED READER v2,0
import SwiftUI
import UniformTypeIdentifiers
import PDFKit
import Combine
import AVFoundation

// MARK: - ViewModel (Logic & State Management)
class SpeedReaderViewModel: NSObject, ObservableObject, AVSpeechSynthesizerDelegate {
    // --- Data ---
    @Published var allWords: [String] = [
        "Welcome.", "This", "prototype", "app", "offers", "a", "speed", "reader",
        "that", "implements", "both", "RSVP", "(Rapid", "Serial", "Visual", "Presentation)",
        "and", "teleprompter-style", "reading", "modes", "with", "voice", "over.",
        "This", "app", "was", "vibe-coded;", "it", "has", "only", "been", "tested", "on", "iOS", "26+,", "on", "an", "iPhone 17.",
        "So,", "apologies", "if", "you", "experience", "issues.",
        "If", "you", "have", "any", "suggestions,", "please",
        "message", "me", "on", "LinkedIn/rdauster."
    ]
    @Published var currentWordIndex: Double = 0.0
    @Published var fileName: String = "No File Selected"
    
    // --- Settings ---
    @Published var wpmSpeed: Int = 300
    @Published var isDarkMode: Bool = true
    @Published var isVoiceEnabled: Bool = false
    
    // --- Customization ---
    @Published var anchorColor: Color = .red
    @Published var fontDesign: ContentView.FontDesignWrapper = .courier
    @Published var fontSizeOption: ContentView.FontSizeOption = .medium
    @Published var sentenceEnding: ContentView.SentenceEndingOption = .fifty // Default 50%
    @Published var currentVoiceId: String = ""
    
    // --- Control State ---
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
    
    // --- Internals ---
    private let speechSynthesizer = AVSpeechSynthesizer()
    private var timerCancellable: AnyCancellable?
    private var lastUpdateTime: TimeInterval = 0
    @Published var availableVoices: [AVSpeechSynthesisVoice] = []
    
    override init() {
        super.init()
        speechSynthesizer.delegate = self
        loadVoices()
    }
    
    // MARK: - Timer Logic (Optimized)
    private func startTimer() {
        stopTimer()
        lastUpdateTime = Date().timeIntervalSince1970
        
        // 20fps check
        timerCancellable = Timer.publish(every: 0.05, on: .main, in: .common)
            .autoconnect()
            .sink { [weak self] _ in
                self?.handleTimerTick()
            }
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
            // Dynamic Sentence Ending Logic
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
    
    // MARK: - Audio Logic
    private func loadVoices() {
        let voices = AVSpeechSynthesisVoice.speechVoices()
        let englishVoices = voices.filter { $0.language.starts(with: "en") }
        
        self.availableVoices = englishVoices.sorted {
            if $0.quality == .enhanced && $1.quality != .enhanced { return true }
            return $0.name < $1.name
        }
        
        if let defaultVoice = englishVoices.first(where: { $0.gender == .female && $0.quality == .enhanced }) ?? englishVoices.first {
            self.currentVoiceId = defaultVoice.identifier
        }
    }
    
    private func startSpeaking() {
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
    
    private func stopSpeaking() {
        speechSynthesizer.stopSpeaking(at: .immediate)
        #if os(iOS)
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        #endif
    }
    
    func speakCurrentSentence() {
        let currentIndexInt = Int(currentWordIndex)
        guard currentIndexInt < allWords.count else { return }
        
        let sentence = getRestOfSentence(from: currentIndexInt)
        let utterance = AVSpeechUtterance(string: sentence)
        
        if let voice = availableVoices.first(where: { $0.identifier == currentVoiceId }) {
            utterance.voice = voice
        }
        
        let baseRate: Float = 0.5
        let normalizedSpeed = Float(wpmSpeed - 300) / 1000.0
        utterance.rate = min(AVSpeechUtteranceMaximumSpeechRate, max(AVSpeechUtteranceMinimumSpeechRate, baseRate + normalizedSpeed))
        
        if speechSynthesizer.isSpeaking {
            speechSynthesizer.stopSpeaking(at: .immediate)
        }
        speechSynthesizer.speak(utterance)
    }
    
    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        DispatchQueue.main.async { [weak self] in
            guard let self = self, self.activelyReading, self.isVoiceEnabled else { return }
            self.jumpToNextSentence()
            if self.activelyReading {
                self.speakCurrentSentence()
            }
        }
    }
    
    // MARK: - Navigation Logic
    func jumpToPreviousSentence() {
        let currentIndexInt = Int(currentWordIndex)
        if currentIndexInt <= 0 { return }
        
        var i = currentIndexInt - 2
        while i >= 0 {
            if isEndingPunctuation(allWords[i]) {
                currentWordIndex = Double(i + 1)
                lastUpdateTime = Date().timeIntervalSince1970
                if activelyReading && isVoiceEnabled { speakCurrentSentence() }
                return
            }
            i -= 1
        }
        currentWordIndex = 0
        lastUpdateTime = Date().timeIntervalSince1970
        if activelyReading && isVoiceEnabled { speakCurrentSentence() }
    }
    
    func jumpToNextSentence() {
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
    
    // MARK: - File Handling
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
                errorMessage = "Could not read text from file."
                showError = true
                return
            }
            
            processContent(content, name: url.lastPathComponent)
        } else {
            errorMessage = "Permission denied to read file."
            showError = true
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
    
    // MARK: - Helpers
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

struct ContentView: View {
    @StateObject private var viewModel = SpeedReaderViewModel()
    @State private var showingFileImporter = false
    @State private var showingSettings = false
    
    var backgroundColor: Color { viewModel.isDarkMode ? .black : .white }
    var primaryTextColor: Color { viewModel.isDarkMode ? .white : .black }
    var secondaryGreyColor: Color { viewModel.isDarkMode ? Color(white: 0.5) : Color.black.opacity(0.5) }
    
    // Settings Enums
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
            case .twentyFive: return 4.0 // 1/4 speed
            case .fifty: return 2.0      // 1/2 speed (Default)
            case .oneHundred: return 1.0 // Normal speed
            }
        }
    }

    var body: some View {
        NavigationStack {
            ZStack {
                backgroundColor.ignoresSafeArea()
                
                VStack(spacing: 0) {
                    
                    // MARK: Top Bar
                    HStack {
                        Spacer()
                        Button {
                            viewModel.activelyReading = false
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
                    
                    // MARK: Reading Area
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
                                    viewModel: viewModel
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
                    .onTapGesture {
                        viewModel.activelyReading.toggle()
                    }
                    
                    Spacer()
                    
                    // MARK: Controls Dashboard
                    VStack(spacing: 25) {
                        
                        // Info & Progress
                        VStack(alignment: .leading, spacing: 12) {
                            Text(viewModel.fileName)
                                .font(.system(size: 17, weight: .medium))
                                .foregroundColor(secondaryGreyColor)
                                .lineLimit(1)
                            
                            GeometryReader { geometry in
                                ZStack(alignment: .leading) {
                                    Capsule()
                                        .fill(secondaryGreyColor.opacity(0.5))
                                        .frame(height: 8)
                                    
                                    Capsule()
                                        .fill(viewModel.isDarkMode ? Color.white : Color.black)
                                        .frame(width: viewModel.calculateBarWidth(totalWidth: geometry.size.width), height: 8)
                                }
                                .gesture(DragGesture(minimumDistance: 0)
                                    .onChanged({ value in
                                        viewModel.activelyReading = false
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
                        
                        // Playback Controls
                        HStack(spacing: 50) {
                            Button(action: viewModel.jumpToPreviousSentence) {
                                Image(systemName: "backward.fill")
                                    .font(.system(size: 28))
                                    .foregroundColor(primaryTextColor)
                            }
                            
                            Button {
                                viewModel.activelyReading.toggle()
                            } label: {
                                Image(systemName: viewModel.activelyReading ? "pause.fill" : "play.fill")
                                    .font(.system(size: 44))
                                    .foregroundColor(primaryTextColor)
                            }
                            
                            Button(action: viewModel.jumpToNextSentence) {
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
                                if viewModel.wpmSpeed > 50 {
                                    viewModel.wpmSpeed -= 50
                                    if viewModel.activelyReading && viewModel.isVoiceEnabled { viewModel.speakCurrentSentence() }
                                }
                            } label: {
                                Image(systemName: "minus")
                                    .font(.system(size: 20, weight: .bold))
                                    .foregroundColor(primaryTextColor)
                            }
                            
                            Text("\(viewModel.wpmSpeed) WPM")
                                .font(.system(size: 18, weight: .bold, design: .monospaced))
                                .foregroundColor(primaryTextColor)
                                .frame(minWidth: 100)
                            
                            Button {
                                if viewModel.wpmSpeed < 1000 {
                                    viewModel.wpmSpeed += 50
                                    if viewModel.activelyReading && viewModel.isVoiceEnabled { viewModel.speakCurrentSentence() }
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
                            Button {
                                viewModel.isVoiceEnabled.toggle()
                                viewModel.activelyReading = false
                            } label: {
                                Image(systemName: viewModel.isVoiceEnabled ? "speaker.slash.fill" : "bubble.right.fill")
                                    .font(.system(size: 22))
                                    .foregroundColor(secondaryGreyColor)
                            }
                            
                            Spacer()
                            
                            Button {
                                viewModel.activelyReading = false
                                showingFileImporter = true
                            } label: {
                                Image(systemName: "square.and.arrow.up")
                                    .font(.system(size: 22))
                                    .foregroundColor(secondaryGreyColor)
                            }
                            
                            Spacer()
                            
                            Button {
                                viewModel.isDarkMode.toggle()
                            } label: {
                                Image(systemName: viewModel.isDarkMode ? "sun.max.fill" : "moon.fill")
                                    .font(.system(size: 22))
                                    .foregroundColor(secondaryGreyColor)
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
                SettingsView(viewModel: viewModel)
            }
        }
        .fileImporter(
            isPresented: $showingFileImporter,
            allowedContentTypes: [UTType.plainText, UTType.pdf, UTType.text],
            allowsMultipleSelection: false
        ) { result in
            if let url = try? result.get().first {
                viewModel.processFile(url: url)
            }
        }
        .alert(isPresented: $viewModel.showError) {
            Alert(title: Text("Error"), message: Text(viewModel.errorMessage), dismissButton: .default(Text("OK")))
        }
    }
}

// MARK: - Subviews

struct SettingsView: View {
    @ObservedObject var viewModel: SpeedReaderViewModel
    
    var body: some View {
        Form {
            Section(header: Text("Text")) {
                // Font
                VStack(alignment: .leading) {
                    Text("Font")
                        .font(.caption)
                        .foregroundColor(Color.primary)
                    Picker("Font", selection: $viewModel.fontDesign) {
                        ForEach(ContentView.FontDesignWrapper.allCases) { design in
                            Text(design.rawValue).tag(design)
                        }
                    }
                    .pickerStyle(SegmentedPickerStyle())
                }
                
                // Font Size
                VStack(alignment: .leading) {
                    Text("Font Size")
                        .font(.caption)
                        .foregroundColor(Color.primary)
                    Picker("Text Size", selection: $viewModel.fontSizeOption) {
                        ForEach(ContentView.FontSizeOption.allCases) { size in
                            Text(size.rawValue).tag(size)
                        }
                    }
                    .pickerStyle(SegmentedPickerStyle())
                }
                
                // Anchor Color
                VStack(alignment: .leading) {
                    Text("Anchor Color")
                        .font(.caption)
                        .foregroundColor(Color.primary)
                    HStack {
                        colorButton(.red)
                        colorButton(.blue)
                        colorButton(.green)
                    }
                }
            }
            
            Section(header: Text("Sentence Ending")) {
                Picker("Wait Duration", selection: $viewModel.sentenceEnding) {
                    ForEach(ContentView.SentenceEndingOption.allCases) { option in
                        Text(option.rawValue).tag(option)
                    }
                }
                .pickerStyle(SegmentedPickerStyle())
            }
            
            Section(header: Text("Audio")) {
                Picker("Reader Voice", selection: $viewModel.currentVoiceId) {
                    ForEach(viewModel.availableVoices, id: \.identifier) { voice in
                        Text("\(voice.name) (\(voice.language))").tag(voice.identifier)
                    }
                }
            }
            
            Section {
                HStack {
                    Spacer()
                    Text("(c) Rodrigo Dauster, 2026")
                        .font(.caption)
                        .foregroundColor(Color.primary)
                    Spacer()
                }
            }
        }
        .navigationTitle("Settings")
        .preferredColorScheme(viewModel.isDarkMode ? .dark : .light)
    }
    
    func colorButton(_ color: Color) -> some View {
        Circle()
            .fill(color)
            .frame(width: 30, height: 30)
            .overlay(
                Circle().stroke(Color.primary, lineWidth: viewModel.anchorColor == color ? 2 : 0)
            )
            .onTapGesture {
                viewModel.anchorColor = color
            }
            .padding(5)
    }
}

struct TeleprompterView: View {
    let allWords: [String]
    let currentIndex: Int
    let textColor: Color
    let fontDesign: Font.Design
    let fontSizeOffset: CGFloat
    let viewModel: SpeedReaderViewModel
    
    var body: some View {
        let range = viewModel.getRestOfSentence(from: currentIndex).isEmpty ? (0,0) : getRange()
        let sentence = viewModel.getRestOfSentence(from: currentIndex)
        
        Text(sentence)
            .font(.system(size: 28 + fontSizeOffset, weight: .medium, design: fontDesign))
            .foregroundColor(textColor)
            .lineSpacing(8)
            .multilineTextAlignment(.center)
            .padding(.horizontal, 20)
    }
    
    func getRange() -> (Int, Int) {
        return (0,0)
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
        let wordLength = word.count
        if wordLength == 0 { return " " }
        let wordCenterIndex = (wordLength - 1) / 2
        let targetWordIndex = wordCenterIndex + (slotIndex - centerSlotIndex)
        
        if targetWordIndex >= 0 && targetWordIndex < wordLength {
            let index = word.index(word.startIndex, offsetBy: targetWordIndex)
            return String(word[index])
        }
        return " "
    }
}

struct ContentView_Previews: PreviewProvider {
    static var previews: some View {
        ContentView()
    }
}
