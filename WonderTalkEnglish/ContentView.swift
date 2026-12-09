import SwiftUI
import UniformTypeIdentifiers

private enum StudyStep: Int, CaseIterable {
    case listen, read, shadow, finish

    var title: String {
        switch self {
        case .listen: "泛听"
        case .read: "原文"
        case .shadow: "跟读"
        case .finish: "完成"
        }
    }

    var symbol: String {
        switch self {
        case .listen: "headphones"
        case .read: "text.book.closed"
        case .shadow: "mic"
        case .finish: "checkmark.seal"
        }
    }
}

private enum CourseScreen {
    case library, detail, study
}

struct ContentView: View {
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.scenePhase) private var scenePhase
    @State private var didLoadProfile = false

    private var compactPhone: Bool { horizontalSizeClass == .compact }

    @StateObject private var courses = CourseStore()
    @StateObject private var audio = AudioStudio()

    // Family profiles are retained; only the adult learning flow is being developed.
    @AppStorage("wt.family.activeProfile") private var activeProfile = "adult"
    @State private var lessonID = "e01"
    @State private var screen: CourseScreen = .library
    @State private var completed = ""
    @State private var abilityLevel = 1
    @State private var sessionCount = 0
    @State private var lastStudied: Date?
    @State private var showAccount = false
    @State private var restoringProfile = false
    @State private var step: StudyStep = .listen
    @State private var sentenceIndex = 0
    @State private var speed = 1.0
    @State private var showTranslation = true
    @State private var showNewLesson = false
    @State private var showTranscriptImport = false
    @State private var showAlignment = false
    @State private var importingAudio = false
    @State private var importingLocalBundle = false
    @State private var showLocalBundleOptions = false
    @State private var overwriteLocalBundle = false
    @State private var alertText: String?

    private let blue = Color(red: 0.07, green: 0.39, blue: 0.96)
    private let yellow = Color(red: 1, green: 0.80, blue: 0.18)

    private var lesson: Lesson? {
        courses.lesson(lessonID) ?? courses.lessons.first
    }

    var body: some View {
        Group {
            if screen == .library {
                CourseLibraryView(
                    courses: courses,
                    onSource: { item in
                        lessonID = item.id
                        screen = .detail
                    },
                    onStudy: { item in
                        lessonID = item.id
                        step = .listen
                        screen = .study
                    },
                    onImport: { showLocalBundleOptions = true },
                    onCreate: { showNewLesson = true },
                    onAccount: { showAccount = true }
                )
            } else {
                VStack(spacing: compactPhone ? 8 : 14) {
                    header
                    if screen == .study, let lesson, !lesson.isKnowledgeEnglish,
                       !lesson.lines.isEmpty {
                        stepsBar
                    }
                    Group {
                        if let lesson {
                            if screen == .detail || lesson.isKnowledgeEnglish || lesson.lines.isEmpty {
                                catalogPage(lesson)
                            } else {
                                switch step {
                                case .listen: listenPage(lesson)
                                case .read: readPage(lesson)
                                case .shadow: shadowPage(lesson)
                                case .finish: finishPage(lesson)
                                }
                            }
                        } else {
                            ContentUnavailableView("尚无课程", systemImage: "books.vertical",
                                description: Text("请返回课程库选择课程。"))
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(.white, in: RoundedRectangle(cornerRadius: 26))
                    .padding(.horizontal, compactPhone ? 8 : 12)
                    .padding(.bottom, compactPhone ? 6 : 10)
                }
                .frame(maxWidth: 800)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                .safeAreaPadding(.top, compactPhone ? 12 : 8)
                .background { blue.ignoresSafeArea() }
            }
        }
        .preferredColorScheme(.light)
        .onAppear {
            // Reappearing after backgrounding must not reset the active player.
            guard !didLoadProfile else { return }
            didLoadProfile = true
            loadProfile()
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background {
                // Background audio is for listening, not microphone recording.
                if audio.isRecording { audio.stopRecording() }
            } else if phase == .active {
                audio.refreshPlaybackState()
            }
        }
        .sheet(isPresented: $showAccount) { accountSheet }
        .onChange(of: activeProfile) { _, _ in loadProfile() }
        .onChange(of: lessonID) { _, value in
            if !restoringProfile {
                resetLesson()
                UserDefaults.standard.set(value, forKey: storageKey("lesson"))
                markActivity()
            }
        }
        .onChange(of: completed) { _, value in
            if !restoringProfile { UserDefaults.standard.set(value, forKey: storageKey("completed")) }
        }
        .onChange(of: abilityLevel) { _, value in
            if !restoringProfile { UserDefaults.standard.set(value, forKey: storageKey("level")) }
        }
        .onChange(of: step) { _, value in
            audio.stopAll()
            if !restoringProfile {
                UserDefaults.standard.set(value.rawValue, forKey: storageKey("step"))
                markActivity()
            }
        }
        .onChange(of: sentenceIndex) { _, value in
            audio.stopAll()
            if !restoringProfile { UserDefaults.standard.set(value, forKey: storageKey("sentenceIndex")) }
        }
        .onChange(of: speed) { _, newValue in audio.setSpeed(Float(newValue)) }
        .onChange(of: audio.errorMessage) { _, newValue in
            if let newValue { alertText = newValue; audio.errorMessage = nil }
        }
        .onChange(of: courses.errorMessage) { _, newValue in
            if let newValue { alertText = newValue; courses.errorMessage = nil }
        }
        .sheet(isPresented: $showNewLesson) {
            NewLessonView { title, category, source, link, rights, transcript in
                if let id = courses.addLesson(title: title, category: category,
                                              sourceName: source, sourceURL: link,
                                              rightsNote: rights, transcript: transcript) {
                    lessonID = id
                    resetLesson()
                    showNewLesson = false
                    screen = .study
                }
            }
        }
        .sheet(isPresented: $showTranscriptImport) {
            if let lesson {
                TranscriptImportView(title: lesson.title) { transcript in
                    courses.setTranscript(lessonID: lesson.id, transcript: transcript)
                    showTranscriptImport = false
                    step = .listen
                }
            }
        }
        .sheet(isPresented: $showAlignment) {
            if let lesson {
                AlignmentView(lessonID: lesson.id, courses: courses, audio: audio)
            }
        }
        .confirmationDialog("批量导入本地课程资料", isPresented: $showLocalBundleOptions,
                            titleVisibility: .visible) {
            Button("仅填补缺失的字幕和音频（推荐）") {
                overwriteLocalBundle = false
                importingLocalBundle = true
            }
            Button("覆盖已有字幕和音频", role: .destructive) {
                overwriteLocalBundle = true
                importingLocalBundle = true
            }
        } message: {
            Text("资料包只在本机导入；根据课程 ID 和来源网址核对。默认不会覆盖已有的字幕、时间戳或音频。")
        }
        .fileImporter(isPresented: $importingLocalBundle, allowedContentTypes: [.json]) { result in
            switch result {
            case .success(let url):
                audio.stopAll()
                do {
                    let summary = try courses.importLocalStudyBundle(
                        from: url, overwriteExisting: overwriteLocalBundle)
                    resetLesson()
                    alertText = summary.message
                } catch {
                    alertText = "资料包导入失败：\(error.localizedDescription)"
                }
            case .failure(let error):
                alertText = "选择资料包失败：\(error.localizedDescription)"
            }
        }
        .fileImporter(isPresented: $importingAudio, allowedContentTypes: [.audio]) { result in
            switch result {
            case .success(let url):
                audio.stopAll()
                courses.importAudio(from: url, for: lessonID)
            case .failure(let error):
                alertText = "文件选择失败：\(error.localizedDescription)"
            }
        }
        .alert("WonderTalk 提示", isPresented: Binding(
            get: { alertText != nil },
            set: { if !$0 { alertText = nil } }
        )) {
            Button("知道了") { alertText = nil }
        } message: {
            Text(alertText ?? "")
        }
    }

    private static let adultLevels = ["A1", "A2", "B1", "B2", "C1", "C2"]

    private func storageKey(_ field: String, profile: String? = nil) -> String {
        "wt.family.\(profile ?? activeProfile).\(field)"
    }

    private func markActivity() {
        let date = Date()
        lastStudied = date
        UserDefaults.standard.set(date, forKey: storageKey("lastStudied"))
    }

    private func saveProfile() {
        let defaults = UserDefaults.standard
        defaults.set(lessonID, forKey: storageKey("lesson"))
        defaults.set(completed, forKey: storageKey("completed"))
        defaults.set(step.rawValue, forKey: storageKey("step"))
        defaults.set(sentenceIndex, forKey: storageKey("sentenceIndex"))
        defaults.set(abilityLevel, forKey: storageKey("level"))
        defaults.set(sessionCount, forKey: storageKey("sessions"))
    }

    private func loadProfile() {
        audio.stopAll()
        restoringProfile = true
        audio.profileID = activeProfile
        let defaults = UserDefaults.standard
        // Preserve existing family-profile progress and older adult V3 data.
        if activeProfile == "adult" && !defaults.bool(forKey: "wt.family.migrated.v3") {
            defaults.set(defaults.string(forKey: "wt.v3.lesson") ?? "e01", forKey: storageKey("lesson"))
            defaults.set(defaults.string(forKey: "wt.v3.completed") ?? "", forKey: storageKey("completed"))
            defaults.set(true, forKey: "wt.family.migrated.v3")
        }
        let saved = defaults.string(forKey: storageKey("lesson")) ??
                    (activeProfile == "adult" ? defaults.string(forKey: "wt.v4.selectedLesson") : nil) ??
                    "e01"
        lessonID = courses.lesson(saved) != nil ? saved : (courses.lessons.first?.id ?? "e01")
        completed = defaults.string(forKey: storageKey("completed")) ??
                    (activeProfile == "adult" ? defaults.string(forKey: "wt.v4.completed") : nil) ??
                    ""
        // Retired courses must not reappear in the local progress counters.
        let retired: Set<String> = ["e17", "e20", "rates", "renaissance"]
        let filteredCompleted = completed.split(separator: ",")
            .map(String.init).filter { !retired.contains($0) }.joined(separator: ",")
        if filteredCompleted != completed {
            completed = filteredCompleted
            defaults.set(completed, forKey: storageKey("completed"))
        }
        let level = defaults.integer(forKey: storageKey("level"))
        abilityLevel = level == 0 ? (activeProfile == "adult" ? 1 : 2) : min(6, max(1, level))
        sessionCount = defaults.integer(forKey: storageKey("sessions"))
        lastStudied = defaults.object(forKey: storageKey("lastStudied")) as? Date
        step = StudyStep(rawValue: defaults.integer(forKey: storageKey("step"))) ?? .listen
        let maxIndex = max(0, (courses.lesson(lessonID)?.lines.count ?? 1) - 1)
        sentenceIndex = min(max(0, defaults.integer(forKey: storageKey("sentenceIndex"))), maxIndex)
        // Defer restoring flag until SwiftUI has processed the restored state.
        DispatchQueue.main.async { self.restoringProfile = false }
    }

    private func switchProfile(_ profile: String) {
        guard profile != activeProfile else { showAccount = false; return }
        saveProfile()
        activeProfile = profile
        showAccount = false
        screen = .library
    }

    private var accountSheet: some View {
        NavigationStack {
            Form {
                Section("家庭学习档案") {
                    Button("妈妈 · 英语学习") { switchProfile("adult") }
                    Button("女儿 · 保留档案（暂不开发）") { switchProfile("daughter") }
                    Text("当前档案：\(activeProfile == "adult" ? "妈妈" : "女儿")")
                        .foregroundStyle(.secondary)
                }
                Section("学习记录 · 当前档案") {
                    LabeledContent("已完成课程", value: "\(completed.split(separator: ",").count) 节")
                    LabeledContent("完成练习次数", value: "\(sessionCount)")
                    LabeledContent("当前课程", value: lesson?.title ?? "未选择")
                    LabeledContent("当前步骤", value: step.title)
                    if let lastStudied {
                        LabeledContent("最近学习", value: lastStudied.formatted(date: .abbreviated, time: .shortened))
                    }
                }
                if activeProfile == "adult" {
                    Section("妈妈的英语等级（手动设置）") {
                        Picker("CEFR 等级", selection: $abilityLevel) {
                            ForEach(1...6, id: \.self) { value in
                                Text(Self.adultLevels[value - 1]).tag(value)
                            }
                        }
                    }
                }
                Section {
                    Text("本机独立保存每个档案的学习进度和跟读录音。这里是本地学习账号档案，不是在线注册登录；跨设备同步尚未接入。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle("我的学习账号")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { showAccount = false }
                }
            }
        }
    }

    private func resetLesson() {
        audio.stopAll()
        sentenceIndex = 0
        step = .listen
    }

    private var header: some View {
        HStack(spacing: 10) {
            Button {
                audio.stopAll()
                screen = .library
            } label: {
                Image(systemName: "chevron.left")
                    .font(.headline)
                    .foregroundStyle(.white)
                    .padding(10)
                    .background(.white.opacity(0.18), in: Circle())
            }
            .accessibilityLabel("返回课程库")

            VStack(alignment: .leading, spacing: 3) {
                Text(screen == .detail ? "课程详情" : "日常英语 · 听说训练")
                    .font(.caption2.bold())
                    .foregroundStyle(.white.opacity(0.8))
                Text(lesson?.title ?? "WonderTalk English")
                    .font(.headline)
                    .foregroundStyle(.white)
                    .lineLimit(1)
            }
            Spacer(minLength: 4)
            Button { showAccount = true } label: {
                Image(systemName: "person.crop.circle.fill")
                    .font(.title2)
                    .foregroundStyle(.white)
                    .padding(8)
                    .background(.white.opacity(0.18), in: Circle())
            }
            .accessibilityLabel("我的学习账号")
            Menu {
                Section("课程管理") {
                    Button("返回课程库", systemImage: "books.vertical") {
                        screen = .library
                    }
                    Button("批量导入本地课程资料包", systemImage: "square.stack.3d.up") {
                        showLocalBundleOptions = true
                    }
                    Button("新建课程", systemImage: "plus") {
                        showNewLesson = true
                    }
                    Button("为当前课程导入 MP3 / M4A", systemImage: "square.and.arrow.down") {
                        importingAudio = true
                    }
                    if let lesson, lesson.lines.isEmpty {
                        Button("为当前课程导入逐句原文", systemImage: "text.badge.plus") {
                            showTranscriptImport = true
                        }
                    }
                    if let lesson, !lesson.lines.isEmpty, !lesson.isKnowledgeEnglish {
                        Button("自动 / 手动逐句对齐", systemImage: "waveform.path") {
                            showAlignment = true
                        }
                    }
                }
            } label: {
                Image(systemName: "ellipsis.circle.fill")
                    .foregroundStyle(.white)
                    .font(.title2)
                    .padding(8)
                    .background(.white.opacity(0.18), in: Circle())
            }
            .accessibilityLabel("课程管理")
        }
        .padding(.horizontal, 18)
        .padding(.top, 4)
    }

    private var stepsBar: some View {
        HStack(spacing: 2) {
            ForEach(StudyStep.allCases, id: \.rawValue) { item in
                Button { step = item } label: {
                    VStack(spacing: 5) {
                        Image(systemName: item.symbol)
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(item == step ? Color.black : blue)
                            .frame(width: compactPhone ? 34 : 38, height: compactPhone ? 34 : 38)
                            .background(item == step ? yellow : .white, in: Circle())
                        Text(item.title)
                            .font(.caption2.bold())
                            .foregroundStyle(item == step ? .white : .white.opacity(0.7))
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 10)
    }

    // On notched/compact iPhones, keep the entire listening lesson scrollable
    // rather than allowing fixed spacers to push playback controls off-screen.
    private func catalogPage(_ lesson: Lesson) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text(lesson.studyMode == "speaking" ? "Speaking · 日常使用" : "Understanding · 知识理解")
                    .font(.caption.bold())
                    .foregroundStyle(blue)
                Text(lesson.title)
                    .font(.title2.bold())
                Text(lesson.subtitle)
                    .font(.headline)
                    .foregroundStyle(.secondary)
                HStack {
                    Label(lesson.level ?? "待分级", systemImage: "chart.bar")
                    Spacer()
                    Text(lesson.sourceName)
                }
                .font(.subheadline)
                if let url = URL(string: lesson.sourceURL), url.scheme == "https" {
                    Link(destination: url) {
                        Label("打开官方课程 / 原始资料", systemImage: "arrow.up.right.square")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                }
                Text(lesson.lines.isEmpty
                    ? "本课程暂无逐句英文原文，可打开来源网站学习或导入资料。"
                    : "已收录 \(lesson.lines.count) 句英文原文；\(lesson.audioFilename != nil || lesson.bundledAudioStem != nil ? "已关联音频" : "尚未关联音频")。")
                    .font(.subheadline)
                Text(lesson.studyMode == "speaking"
                    ? "建议：原站泛听 → 阅读原站文字稿 → 精听 → 跟读 → 日常复述和互动。"
                    : "建议：了解背景 → 原站泛听 → 阅读原文 → 精听 → 用中文验证理解。")
                    .font(.subheadline)
                if let guide = lesson.studyGuide {
                    Divider()
                    Text("学习目标").font(.headline)
                    Text(guide.goal).font(.subheadline)
                    Text("训练流程").font(.headline)
                    ForEach(guide.steps.indices, id: \.self) { index in
                        Text("\(index + 1). \(guide.steps[index])")
                            .font(.subheadline)
                    }
                    Text("理解与应用").font(.headline)
                    ForEach(guide.comprehensionPrompts.indices, id: \.self) { index in
                        Text("\(index + 1). \(guide.comprehensionPrompts[index])")
                            .font(.subheadline)
                    }
                }
                Button("导入有使用权限的逐句英文原文") {
                    showTranscriptImport = true
                }
                .buttonStyle(.bordered)
                Button("导入本地合法音频 (MP3 / M4A)") {
                    importingAudio = true
                }
                .buttonStyle(.bordered)
                if !lesson.isKnowledgeEnglish {
                    Button {
                        step = .listen
                        screen = .study
                    } label: {
                        Label("进入听力、阅读和跟读训练", systemImage: "play.circle")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                }
                sourceLine(lesson)
            }
            .padding(compactPhone ? 16 : 22)
            .frame(maxWidth: .infinity, alignment: .topLeading)
        }
    }

    private func listenPage(_ lesson: Lesson) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: compactPhone ? 12 : 18) {
                heading("01", "Blind Listening",
                        subtitle: "先泛听整篇文章，不看原文，抓住主题和逻辑。",
                        lesson: lesson)

                VStack(spacing: compactPhone ? 8 : 18) {
                    Image(systemName: "headphones.circle.fill")
                        .font(.system(size: compactPhone ? 54 : 82))
                        .foregroundStyle(blue)
                    Text(lesson.subtitle)
                        .font(compactPhone ? .headline : .title3.weight(.medium))
                        .multilineTextAlignment(.center)
                    Text("Listen for the main idea, not every word.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, compactPhone ? 4 : 16)

                audioProgress

                HStack(spacing: compactPhone ? 20 : 28) {
                    Button {
                        audio.seek(to: max(0, audio.currentTime - 10))
                    } label: {
                        Image(systemName: "gobackward.10").font(.title)
                    }
                    Button {
                        audio.toggleFull(lesson, mediaDirectory: courses.mediaDirectory,
                                         speed: Float(speed))
                    } label: {
                        Image(systemName: audio.isPlaying && audio.currentKey == "full_\(lesson.id)"
                              ? "pause.fill" : "play.fill")
                            .font(.system(size: compactPhone ? 24 : 28, weight: .bold))
                            .foregroundStyle(.black)
                            .frame(width: compactPhone ? 64 : 80,
                                   height: compactPhone ? 64 : 80)
                            .background(yellow, in: Circle())
                    }
                    Button {
                        audio.seek(to: audio.currentTime + 10)
                    } label: {
                        Image(systemName: "goforward.10").font(.title)
                    }
                }
                .foregroundStyle(blue)
                .frame(maxWidth: .infinity)

                speedPicker
                if lesson.audioFilename == nil && lesson.bundledAudioStem == nil {
                    Button("尚无音频 · 点击导入 MP3") { importingAudio = true }
                        .buttonStyle(.bordered)
                }
                sourceLine(lesson)
                Button("下一步 · 阅读原文") { step = .read }
                    .buttonStyle(.borderedProminent)
                    .tint(blue)
                    .frame(maxWidth: .infinity)
            }
            .padding(compactPhone ? 16 : 22)
            .frame(maxWidth: .infinity, alignment: .topLeading)
        }
        .scrollBounceBehavior(.basedOnSize)
    }

    private func readPage(_ lesson: Lesson) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            heading("02", "Read & Understand", subtitle: "逐句阅读。点击扬声器，收听与原音频对齐的句子。", lesson: lesson)
            HStack {
                Toggle("中文释义", isOn: $showTranslation)
                    .font(.subheadline)
                Spacer(minLength: 8)
                Button("对齐时间") { showAlignment = true }
                    .font(.subheadline.bold())
            }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 12) {
                    ForEach(lesson.lines) { line in
                        VStack(alignment: .leading, spacing: 8) {
                            HStack(alignment: .top, spacing: 10) {
                                Text(line.english)
                                    .font(.system(size: 18, weight: .medium))
                                    .lineSpacing(4)
                                Spacer(minLength: 3)
                                Button {
                                    audio.playSentence(lesson, index: line.id,
                                                       mediaDirectory: courses.mediaDirectory,
                                                       speed: Float(speed))
                                } label: {
                                    Image(systemName: "speaker.wave.2.fill")
                                        .foregroundStyle(.orange)
                                }
                            }
                            if showTranslation && !line.chinese.isEmpty {
                                Text(line.chinese)
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                            }
                            if line.isAligned {
                                Text("\(formatTime(line.start ?? 0)) – \(formatTime(line.end ?? 0))")
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .padding(13)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color(red: 0.96, green: 0.97, blue: 0.99),
                                    in: RoundedRectangle(cornerRadius: 12))
                    }
                }
            }
            Button("下一步 · 逐句跟读") {
                sentenceIndex = 0
                step = .shadow
            }
            .buttonStyle(.borderedProminent)
            .tint(blue)
        }
        .padding(compactPhone ? 14 : 18)
    }

    private func shadowPage(_ lesson: Lesson) -> some View {
        let index = min(sentenceIndex, max(0, lesson.lines.count - 1))
        let line = lesson.lines[index]
        return VStack(alignment: .leading, spacing: compactPhone ? 9 : 14) {
            HStack {
                Text("Sentence \(index + 1)/\(lesson.lines.count)")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.secondary)
                Spacer()
                Text("SHADOWING")
                    .font(.caption.bold())
                    .foregroundStyle(blue)
            }
            speedPicker
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    HStack(alignment: .top) {
                        Text(line.english)
                            .font(.system(size: compactPhone ? 23 : 27, weight: .bold))
                            .foregroundStyle(Color(red: 0.29, green: 0.41, blue: 0.57))
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 5)
                        Button {
                            audio.playSentence(lesson, index: index,
                                               mediaDirectory: courses.mediaDirectory,
                                               speed: Float(speed))
                        } label: {
                            Image(systemName: "speaker.wave.2.fill")
                                .font(.title3)
                                .foregroundStyle(.orange)
                        }
                    }
                    if !line.chinese.isEmpty {
                        Text(line.chinese)
                            .font(.title3)
                            .foregroundStyle(.secondary)
                    }
                    Button {
                        audio.playSentence(lesson, index: index,
                                           mediaDirectory: courses.mediaDirectory,
                                           speed: Float(speed))
                    } label: {
                        Label("播放真人示范 / 单句音频", systemImage: "play.circle.fill")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    if !line.isAligned && lesson.isImported {
                        Button("本句尚未对齐 · 前往标记时间") { showAlignment = true }
                            .font(.caption)
                    }
                    if audio.hasRecording(lessonID: lesson.id, sentenceIndex: index) {
                        Button {
                            audio.playRecording(lessonID: lesson.id, sentenceIndex: index)
                        } label: {
                            Label("回放我的录音", systemImage: "waveform")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.top, 12)
            }
            HStack {
                Text("第 \(index + 1) 句")
                Slider(value: Binding(
                    get: { Double(index) },
                    set: { sentenceIndex = Int($0.rounded()) }
                ), in: 0...Double(max(1, lesson.lines.count - 1)), step: 1)
                Text("共 \(lesson.lines.count) 句")
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            HStack(spacing: 12) {
                Button { sentenceIndex = max(0, index - 1) } label: {
                    control("backward.end.fill", "上一句")
                }
                .disabled(index == 0)
                Spacer()
                Button {
                    if audio.isRecording {
                        audio.stopRecording()
                    } else {
                        audio.requestRecording(lessonID: lesson.id, sentenceIndex: index)
                    }
                } label: {
                    VStack(spacing: 8) {
                        Image(systemName: audio.isRecording ? "stop.fill" : "mic.fill")
                            .font(.system(size: 34, weight: .bold))
                            .foregroundStyle(.black)
                            .frame(width: compactPhone ? 72 : 92,
                                   height: compactPhone ? 72 : 92)
                            .background(audio.isRecording ? Color.red : yellow, in: Circle())
                        Text(audio.isRecording ? "停止录音" : "点击录音")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer()
                Button {
                    if index < lesson.lines.count - 1 {
                        sentenceIndex += 1
                    } else {
                        step = .finish
                    }
                } label: {
                    control("forward.end.fill", index == lesson.lines.count - 1 ? "完成" : "下一句")
                }
            }
            .buttonStyle(.plain)
        }
        .padding(compactPhone ? 12 : 20)
    }

    private func finishPage(_ lesson: Lesson) -> some View {
        let count = lesson.lines.filter {
            audio.hasRecording(lessonID: lesson.id, sentenceIndex: $0.id)
        }.count
        return VStack(spacing: 20) {
            Spacer()
            Image(systemName: "checkmark.seal.fill")
                .font(.system(size: 78))
                .foregroundStyle(.green)
            Text("Lesson Complete")
                .font(.largeTitle.bold())
            Text("已录制 \(count) / \(lesson.lines.count) 句\n录音保存在当前设备。")
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
            Button {
                let ids = Set(completed.split(separator: ",").map(String.init))
                completed = ids.union([lesson.id]).sorted().joined(separator: ",")
                sessionCount += 1
                UserDefaults.standard.set(sessionCount, forKey: storageKey("sessions"))
                markActivity()
            } label: {
                Label(completed.split(separator: ",").contains(Substring(lesson.id))
                      ? "已保存学习进度" : "保存完成记录", systemImage: "checkmark.circle")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .tint(blue)
            Button("重新学习") { step = .listen; sentenceIndex = 0 }
                .buttonStyle(.bordered)
            Spacer()
        }
        .padding(24)
        .frame(maxWidth: .infinity)
    }

    private func heading(_ number: String, _ title: String, subtitle: String,
                         lesson: Lesson) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("STEP \(number) · \(lesson.category)")
                .font(.caption.bold())
                .foregroundStyle(blue)
            Text(title)
                .font(.system(size: compactPhone ? 23 : 26, weight: .semibold, design: .serif))
            Text(subtitle)
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
    }

    @ViewBuilder
    private func sourceLine(_ lesson: Lesson) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            if !lesson.sourceName.isEmpty {
                Text("来源：\(lesson.sourceName)")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            if let url = URL(string: lesson.sourceURL),
               url.scheme == "https" {
                Link("打开原始资料", destination: url)
                    .font(.caption)
            }
            if !lesson.rightsNote.isEmpty {
                Text(lesson.rightsNote)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(3)
            }
        }
    }

    private var speedPicker: some View {
        Picker("语速", selection: $speed) {
            Text("0.8×").tag(0.8)
            Text("1.0×").tag(1.0)
            Text("1.25×").tag(1.25)
        }
        .pickerStyle(.segmented)
    }

    private var audioProgress: some View {
        VStack(spacing: 4) {
            Slider(value: Binding(
                get: { min(audio.currentTime, max(1, audio.duration)) },
                set: { audio.seek(to: $0) }
            ), in: 0...max(1, audio.duration))
            .tint(yellow)
            HStack {
                Text(formatTime(audio.currentTime))
                Spacer()
                Text(formatTime(audio.duration))
            }
            .font(.caption.monospacedDigit())
            .foregroundStyle(.secondary)
        }
    }

    private func control(_ symbol: String, _ text: String) -> some View {
        VStack(spacing: 8) {
            Image(systemName: symbol)
                .font(.title2)
                .frame(width: 52, height: 52)
                .background(Color(red: 0.90, green: 0.94, blue: 1), in: Circle())
            Text(text).font(.caption)
        }
        .foregroundStyle(.secondary)
    }
}

// MARK: - Create a lesson by pasting a sentence-per-line transcript

private struct NewLessonView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var title = ""
    @State private var category = "FINANCE · B1–B2"
    @State private var sourceName = "VOA Learning English"
    @State private var sourceURL = ""
    @State private var rightsNote = "Please verify that this recording and text are VOA-owned, not third-party material. Credit: learningenglish.voanews.com"
    @State private var transcript = ""

    let onCreate: (String, String, String, String, String, String) -> Void

    var body: some View {
        NavigationStack {
            Form {
                Section("课程信息") {
                    TextField("课程标题", text: $title)
                    TextField("分类 / 难度", text: $category)
                    TextField("素材来源", text: $sourceName)
                    TextField("原文网址（https://）", text: $sourceURL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }
                Section("英文原文 · 每行一句") {
                    Text("请从有合法使用权限的素材中整理英文原文，一行一个句子。可先只输入 5–10 句测试。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    TextEditor(text: $transcript)
                        .frame(minHeight: 220)
                        .font(.body)
                }
                Section("来源与授权记录") {
                    TextEditor(text: $rightsNote)
                        .frame(minHeight: 90)
                }
                Section {
                    Text("创建后选择 MP3 / M4A。真人长录音还需逐句标记时间，才能准确跟读。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle("导入英语课程")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("创建") {
                        onCreate(title, category, sourceName, sourceURL,
                                 rightsNote, transcript)
                    }
                    .disabled(title.trimmingCharacters(in: .whitespaces).isEmpty ||
                              transcript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
    }
}

private struct TranscriptImportView: View {
    @Environment(\.dismiss) private var dismiss
    let title: String
    let onSave: (String) -> Void
    @State private var transcript = ""

    var body: some View {
        NavigationStack {
            Form {
                Section("课程") { Text(title) }
                Section("有合法使用权限的英文原文（每行一句）") {
                    TextEditor(text: $transcript)
                        .frame(minHeight: 240)
                }
                Section {
                    Text("添加原文后可进入应用内阅读和跟读页面。逐句播放仍需导入本地音频并手工对齐时间。")
                        .font(.caption)
                }
            }
            .navigationTitle("导入课程原文")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") { onSave(transcript) }
                        .disabled(transcript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
    }
}

// MARK: - Manual sentence-level alignment for genuine long recordings

private struct AlignmentView: View {
    @Environment(\.dismiss) private var dismiss
    let lessonID: String
    @ObservedObject var courses: CourseStore
    @ObservedObject var audio: AudioStudio
    @State private var index = 0
    @State private var speed = 1.0
    @State private var translation = ""
    @StateObject private var aligner = SentenceAutoAligner()
    @State private var allowAppleOnline = false
    @State private var overwriteManual = false
    @State private var showSaveConfirmation = false
    @State private var saveNotice = ""

    private var lesson: Lesson? { courses.lesson(lessonID) }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                if let lesson, !lesson.lines.isEmpty {
                    autoAlignmentPanel(lesson)
                    Divider()
                    Text("手动微调").font(.headline)
                    let line = lesson.lines[min(index, lesson.lines.count - 1)]
                    Text("第 \(index + 1) / \(lesson.lines.count) 句")
                        .font(.headline)
                    Text(line.english)
                        .font(.title3.bold())
                        .fixedSize(horizontal: false, vertical: true)
                    HStack {
                        Text("起点：\(stamp(line.start))")
                        Spacer()
                        Text("终点：\(stamp(line.end))")
                    }
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(.secondary)
                    HStack {
                        Button(audio.isPlaying ? "暂停" : "播放整篇") {
                            audio.toggleFull(lesson, mediaDirectory: courses.mediaDirectory,
                                             speed: Float(speed))
                        }
                        .buttonStyle(.borderedProminent)
                        Button("试听本句") {
                            audio.playSentence(lesson, index: index,
                                               mediaDirectory: courses.mediaDirectory,
                                               speed: Float(speed))
                        }
                        .buttonStyle(.bordered)
                    }
                    Slider(value: Binding(
                        get: { min(audio.currentTime, max(1, audio.duration)) },
                        set: { audio.seek(to: $0) }
                    ), in: 0...max(1, audio.duration))
                    HStack {
                        Text("播放位置 \(stamp(audio.currentTime))")
                        Spacer()
                        Text("总时长 \(stamp(audio.duration))")
                    }
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                    HStack(spacing: 10) {
                        Button("设为本句起点") {
                            courses.setBoundary(lessonID: lessonID, lineIndex: index,
                                                isStart: true, seconds: audio.currentTime)
                        }
                        .buttonStyle(.borderedProminent)
                        Button("设为本句终点") {
                            courses.setBoundary(lessonID: lessonID, lineIndex: index,
                                                isStart: false, seconds: audio.currentTime)
                        }
                        .buttonStyle(.borderedProminent)
                    }
                    HStack {
                        Button("上一句") { index = max(0, index - 1) }
                            .disabled(index == 0)
                        Spacer()
                        Button("下一句") { index = min(lesson.lines.count - 1, index + 1) }
                            .disabled(index >= lesson.lines.count - 1)
                    }
                    .buttonStyle(.bordered)
                    Divider()
                    Text("自动对齐后可以在这里试听并修正单句边界；手动标记的时间会立即保存在本机。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 0)
                } else {
                    Text("找不到课程。")
                }
            }
            .padding(20)
            }
            .navigationTitle("逐句时间对齐")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { audio.stopPlayback(); dismiss() }
                }
            }
            .confirmationDialog("确认保存自动对齐结果？", isPresented: $showSaveConfirmation,
                                titleVisibility: .visible) {
                Button("保存匹配的句子") {
                    let count = courses.applyAutoAlignment(
                        lessonID: lessonID, suggestions: aligner.suggestions,
                        overwriteExisting: overwriteManual)
                    saveNotice = "已保存 \(count) 句时间区间。其他句子和原有录音不受影响。"
                }
            } message: {
                Text(overwriteManual
                     ? "将覆盖已手动对齐的句子时间；英文原文和音频不变。"
                     : "只填写尚未对齐的句子；原有手动对齐时间不变。")
            }
            .onDisappear { aligner.cancel(); audio.stopPlayback() }
        }
    }

    private func autoAlignmentPanel(_ lesson: Lesson) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("自动逐句对齐", systemImage: "waveform.badge.magnifyingglass")
                .font(.headline)
            Text("用英语语音识别获得单词时间戳，再匹配已导入的逐句英文。只生成建议，不会自动覆盖原文或时间。")
                .font(.caption)
                .foregroundStyle(.secondary)
            Toggle("允许 Apple 在线识别（仅设备不支持离线时）", isOn: $allowAppleOnline)
                .font(.caption)
            Text("默认优先设备端识别。开启在线选项后，如设备不支持离线识别，音频可能发送至 Apple 的语音识别服务。")
                .font(.caption2)
                .foregroundStyle(.secondary)
            Button {
                audio.stopPlayback()
                aligner.start(lesson: lesson, mediaDirectory: courses.mediaDirectory,
                              allowAppleOnline: allowAppleOnline)
                saveNotice = ""
            } label: {
                Label(aligner.working ? "正在自动对齐…" : "开始自动对齐整篇",
                      systemImage: "waveform.path")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .disabled(aligner.working)
            if aligner.working {
                ProgressView(aligner.progress)
                Button("取消识别") { aligner.cancel() }
                    .buttonStyle(.bordered)
            }
            if !aligner.status.isEmpty {
                Text(aligner.status)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            if !aligner.suggestions.isEmpty {
                Toggle("覆盖已有手动时间戳", isOn: $overwriteManual)
                    .font(.subheadline)
                Text("预览：点击“试听”检查切句位置。匹配率表示文字吻合度，不是发音评分。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                ForEach(Array(aligner.suggestions.prefix(8))) { item in
                    HStack(spacing: 8) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("第 \(item.index + 1) 句 · \(stamp(item.start)) – \(stamp(item.end))")
                                .font(.caption.bold())
                            Text("匹配 \(item.matchedWords)/\(item.expectedWords) 词")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("试听") {
                            index = item.index
                            audio.previewAlignment(lesson, start: item.start, end: item.end,
                                                   mediaDirectory: courses.mediaDirectory)
                        }
                        .buttonStyle(.bordered)
                    }
                }
                if aligner.suggestions.count > 8 {
                    Text("其余 \(aligner.suggestions.count - 8) 句将在保存后可逐句试听、手动微调。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Button("确认并保存 \(aligner.suggestions.count) 句的建议") {
                    showSaveConfirmation = true
                }
                .buttonStyle(.borderedProminent)
            }
            if !saveNotice.isEmpty {
                Text(saveNotice)
                    .font(.subheadline)
                    .foregroundStyle(.green)
            }
        }
    }

    private func stamp(_ time: Double?) -> String {
        guard let time, time.isFinite else { return "--:--.-" }
        let value = max(0, time)
        return String(format: "%02d:%04.1f", Int(value) / 60, value.truncatingRemainder(dividingBy: 60))
    }
}

private func formatTime(_ time: Double) -> String {
    let value = Int(max(0, time.isFinite ? time : 0))
    return String(format: "%02d:%02d", value / 60, value % 60)
}