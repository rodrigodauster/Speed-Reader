import SwiftUI
import UniformTypeIdentifiers
import PDFKit
import Combine

struct ContentView: View {
    // MARK: - State Variables
    
    // Data
    @State private var allWords: [String] = ["Welcome", "to", "Speed", "Reader.", "Press", "play", "to", "start."]
    @State private var currentWordIndex: Double = 0.0
    @State private var fileName: String = "No File Selected"
    
    // Settings
    @State private var wpmSpeed: Int = 300
    @State private var isDarkMode: Bool = true
    
    // Control State
    @State private var activelyReading: Bool = false
    @State private var showingFileImporter = false
    @State private var showError: Bool = false
    @State private var errorMessage: String = ""
    
    // Timer State
    @State private var lastUpdateTime: TimeInterval = 0
    let timer = Timer.publish(every: 0.01, on: .main, in: .common).autoconnect()

    // MARK: - Colors & Design
    var backgroundColor: Color { isDarkMode ? .black : .white }
    var primaryTextColor: Color { isDarkMode ? .white : .black }
    
    // The specific Grey color for File Name & Bottom Icons
    var secondaryGreyColor: Color { isDarkMode ? Color(white: 0.5) : Color.black.opacity(0.5) }

    var body: some View {
        ZStack {
            backgroundColor.ignoresSafeArea()
            
            VStack(spacing: 0) {
                Spacer()
                
                // MARK: 1. The Reading Area (RSVP)
                VStack {
                    if !allWords.isEmpty,
                       Int(currentWordIndex) >= 0,
                       Int(currentWordIndex) < allWords.count {
                        
                        RSVPTextView(word: allWords[Int(currentWordIndex)], textColor: primaryTextColor)
                    } else {
                        Text("...")
                            .foregroundColor(primaryTextColor)
                    }
                }
                .frame(height: 140)
                .onTapGesture {
                    activelyReading.toggle()
                }
                
                Spacer()
                
                // MARK: 2. Controls Dashboard
                VStack(spacing: 25) {
                    
                    // --- Document Info & Progress ---
                    VStack(alignment: .leading, spacing: 12) {
                        // File Name (Grey)
                        Text(fileName)
                            .font(.subheadline)
                            .foregroundColor(secondaryGreyColor)
                            .lineLimit(1)
                        
                        // CUSTOM PROGRESS BAR (Thicker & Whiter)
                        GeometryReader { geometry in
                            ZStack(alignment: .leading) {
                                // 1. Track (Unread - Dark Grey)
                                Capsule()
                                    .fill(Color.gray.opacity(0.3))
                                    .frame(height: 8) // Thicker bar
                                
                                // 2. Progress (Read - Bright White)
                                Capsule()
                                    .fill(isDarkMode ? Color.white : Color.black)
                                    .frame(width: calculateBarWidth(totalWidth: geometry.size.width), height: 8)
                            }
                            // Scrubbing Logic
                            .gesture(DragGesture(minimumDistance: 0)
                                .onChanged({ value in
                                    activelyReading = false
                                    let percentage = min(max(0, value.location.x / geometry.size.width), 1)
                                    currentWordIndex = Double(percentage) * Double(max(allWords.count - 1, 1))
                                }))
                        }
                        .frame(height: 8) // Reserve layout space
                        
                        // Percentage Display
                        HStack {
                            Spacer()
                            Text(calculatePercentage())
                                .font(.caption)
                                .monospacedDigit()
                                .foregroundColor(secondaryGreyColor)
                        }
                    }
                    .padding(.horizontal, 30)
                    
                    // --- Playback Controls ---
                    HStack(spacing: 50) {
                        Button(action: jumpToPreviousSentence) {
                            Image(systemName: "backward.fill")
                                .font(.system(size: 28))
                                .foregroundColor(primaryTextColor)
                        }
                        .buttonStyle(PlainButtonStyle())
                        
                        Button(action: { activelyReading.toggle() }) {
                            Image(systemName: activelyReading ? "pause.fill" : "play.fill")
                                .font(.system(size: 44))
                                .foregroundColor(primaryTextColor)
                        }
                        .buttonStyle(PlainButtonStyle())
                        
                        Button(action: jumpToNextSentence) {
                            Image(systemName: "forward.fill")
                                .font(.system(size: 28))
                                .foregroundColor(primaryTextColor)
                        }
                        .buttonStyle(PlainButtonStyle())
                    }
                    .padding(.vertical, 10)
                    
                    // --- Speed Controls ---
                    HStack(spacing: 30) {
                        Button(action: { if wpmSpeed > 50 { wpmSpeed -= 50 } }) {
                            Image(systemName: "minus")
                                .font(.system(size: 20, weight: .bold))
                                .foregroundColor(primaryTextColor)
                        }
                        .buttonStyle(PlainButtonStyle())
                        
                        Text("\(wpmSpeed) WPM")
                            .font(.system(size: 18, weight: .bold, design: .monospaced))
                            .foregroundColor(primaryTextColor)
                            .frame(minWidth: 100)
                        
                        Button(action: { if wpmSpeed < 1000 { wpmSpeed += 50 } }) {
                            Image(systemName: "plus")
                                .font(.system(size: 20, weight: .bold))
                                .foregroundColor(primaryTextColor)
                        }
                        .buttonStyle(PlainButtonStyle())
                    }
                    
                    // --- Bottom Toolbar (Icons match Filename Grey) ---
                    HStack {
                        // 1. Voice Over
                        Button(action: { /* Inactive */ }) {
                            Image(systemName: "bubble.right.fill")
                                .font(.system(size: 22))
                                .foregroundColor(secondaryGreyColor)
                        }
                        .buttonStyle(PlainButtonStyle())
                        
                        Spacer()
                        
                        // 2. Upload Button
                        Button(action: { showingFileImporter = true }) {
                            Image(systemName: "square.and.arrow.up")
                                .font(.system(size: 22))
                                .foregroundColor(secondaryGreyColor)
                        }
                        .buttonStyle(PlainButtonStyle())
                        
                        Spacer()
                        
                        // 3. Theme Toggle
                        Button(action: { isDarkMode.toggle() }) {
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
        // MARK: Timer & Logic
        .onReceive(timer) { _ in
            guard activelyReading else { return }
            let now = Date().timeIntervalSince1970
            let currentIndexInt = Int(currentWordIndex)
            var requiredDuration = 60.0 / Double(wpmSpeed)
            
            if currentIndexInt < allWords.count {
                let currentWord = allWords[currentIndexInt]
                if isEndingPunctuation(currentWord) {
                    requiredDuration *= 2.0
                }
            }
            
            if now - lastUpdateTime >= requiredDuration {
                if currentIndexInt < allWords.count - 1 {
                    currentWordIndex += 1
                    lastUpdateTime = now
                } else {
                    activelyReading = false
                    currentWordIndex = 0
                }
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
        }
    }
    
    // MARK: - Helpers
    func calculateBarWidth(totalWidth: CGFloat) -> CGFloat {
        if allWords.isEmpty { return 0 }
        let progress = currentWordIndex / Double(max(allWords.count - 1, 1))
        return totalWidth * CGFloat(progress)
    }
    
    func calculatePercentage() -> String {
        if allWords.isEmpty { return "0%" }
        let progress = Double(currentWordIndex + 1) / Double(allWords.count)
        let percent = Int(progress * 100)
        return "\(percent)%"
    }
    
    func isEndingPunctuation(_ word: String) -> Bool {
        return word.hasSuffix(".") || word.hasSuffix("!") || word.hasSuffix("?")
    }
    
    func jumpToPreviousSentence() {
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
    
    // MARK: - File Handling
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
        
        self.activelyReading = false
        self.allWords = words
        self.currentWordIndex = 0
        self.fileName = name
    }
}

// MARK: - RSVP Text View
struct RSVPTextView: View {
    let word: String
    let textColor: Color
    
    let totalSlots = 21
    let centerSlotIndex = 10
    let fixedFontSize: CGFloat = 32
    let monospaceWidth: CGFloat = 20
    
    var characters: [String] { word.map { String($0) } }
    
    var body: some View {
        HStack(spacing: 0) {
            ForEach(0..<totalSlots, id: \.self) { slotIndex in
                Text(getCharacterForSlot(slotIndex))
                    .font(.system(size: fixedFontSize, weight: .medium, design: .monospaced))
                    .foregroundColor(slotIndex == centerSlotIndex ? .red : textColor)
                    .frame(width: monospaceWidth, alignment: .center)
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

