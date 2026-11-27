import SwiftUI
import UniformTypeIdentifiers
import UserNotifications
import WebKit

@main
@MainActor
struct PSPKGApp: App {
    var body: some Scene {
        WindowGroup { PackageManager() }
    }
}

@MainActor
private struct PackageManager: View {
    @StateObject private var downloads = Downloads()
    @AppStorage("language") private var language = ""
    @AppStorage("theme") private var theme = "system"
    @AppStorage("blockAds") private var blockAds = true
    @AppStorage("notify") private var notify = false
    @State private var address = ""
    @State private var search = ""
    @State private var selection = 0
    @State private var importer = false
    @State private var page: URL?
    @State private var pendingDeletion: URL?

    private static let languages = [
        ("ar", "العربية"), ("ckb", "کوردی"), ("de", "Deutsch"), ("en", "English"),
        ("es", "Español"), ("fa", "فارسی"), ("fr", "Français"), ("hi", "हिन्दी"),
        ("id", "Indonesia"), ("it", "Italiano"), ("nl", "Nederlands"), ("pl", "Polski"),
        ("pt", "Português"), ("ru", "Русский"), ("tr", "Türkçe"), ("ur", "اردو")
    ]
    private static let strings: [String: [String: String]] = Dictionary(
        uniqueKeysWithValues: languages.map { code, _ in
            let url = Bundle.main.url(forResource: code, withExtension: "tsv")
            let data = url.flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? ""
            let entries = data.split(whereSeparator: \.isNewline).reduce(into: [String: String]()) { result, line in
                let fields = line.split(separator: "\t", maxSplits: 1)
                if fields.count == 2 { result[String(fields[0])] = String(fields[1]) }
            }
            return (code, entries)
        }
    )

    private var code: String {
        if !language.isEmpty { return language }
        let device = Locale.current.language.languageCode?.identifier ?? "en"
        return Self.languages.contains { $0.0 == device } ? device : "en"
    }

    private func t(_ arabic: String, _ english: String) -> String {
        if code == "ar" { return arabic }
        return Self.strings[code]?[arabic] ?? english
    }

    private var link: URL? {
        guard let url = URL(string: address.trimmingCharacters(in: .whitespacesAndNewlines)),
              url.scheme?.lowercased() == "https", url.host != nil,
              url.user == nil, url.password == nil else { return nil }
        return url
    }

    var body: some View {
        TabView(selection: $selection) {
            NavigationStack { home }
                .tabItem { Label(t("الرئيسية", "Home"), systemImage: "house") }.tag(0)
            NavigationStack { library }
                .tabItem { Label(t("التحميلات", "Downloads"), systemImage: "arrow.down.circle") }.tag(1)
            NavigationStack { settings }
                .tabItem { Label(t("الإعدادات", "Settings"), systemImage: "gearshape") }.tag(2)
        }
        .tint(.blue)
        .preferredColorScheme(theme == "dark" ? .dark : theme == "light" ? .light : nil)
        .environment(\.locale, Locale(identifier: code))
        .environment(\.layoutDirection, ["ar", "fa", "ur", "ckb"].contains(code) ? .rightToLeft : .leftToRight)
        .fileImporter(isPresented: $importer, allowedContentTypes: [.item]) { result in
            switch result {
            case .success(let url): downloads.importFile(url)
            case .failure(let error): downloads.error = error.localizedDescription
            }
        }
        .alert(t("تعذر إكمال العملية", "Operation failed"), isPresented: Binding(
            get: { downloads.error != nil },
            set: { if !$0 { downloads.error = nil } }
        )) {
            Button(t("إغلاق", "Close"), role: .cancel) { downloads.error = nil }
        } message: {
            Text(downloads.error ?? "")
        }
    }

    private var home: some View {
        List {
            Section {
                TextField("https://", text: $address)
                    .keyboardType(.URL)
                    .textContentType(.URL)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                    .environment(\.layoutDirection, .leftToRight)
                Button {
                    guard let link else { return }
                    downloads.begin(link, notify: notify, title: t("اكتمل", "Download complete"))
                    selection = 1
                } label: { Label(t("تحميل", "Download"), systemImage: "arrow.down") }
                    .disabled(link == nil || downloads.progress != nil)
                Button {
                    page = link
                } label: { Label(t("فتح", "Open"), systemImage: "safari") }
                    .disabled(link == nil)
            } header: {
                Text(t("رابط مباشر", "Direct link"))
                    .font(["ar", "fa", "ur", "ckb"].contains(code) ? .custom("Tajawal-Bold", size: 15, relativeTo: .subheadline) : .subheadline)
            }
        }
        .navigationTitle("PSPKG")
        .navigationDestination(isPresented: Binding(
            get: { page != nil }, set: { if !$0 { page = nil } }
        )) {
            if let page {
                Browser(url: page, blockAds: blockAds)
                    .navigationTitle(page.host ?? "PSPKG")
                    .navigationBarTitleDisplayMode(.inline)
            }
        }
    }

    private var library: some View {
        List {
            if let progress = downloads.progress {
                Section {
                    ProgressView(value: progress)
                    Button(t("إلغاء", "Cancel"), role: .cancel) { downloads.cancel() }
                }
            }
            let results = downloads.files.filter {
                search.isEmpty || $0.lastPathComponent.localizedCaseInsensitiveContains(search)
            }
            if results.isEmpty {
                ContentUnavailableView(
                    t("لا توجد ملفات", "No files"), systemImage: "shippingbox"
                )
            }
            ForEach(results, id: \.self) { file in
                HStack {
                    Label(file.lastPathComponent, systemImage: "doc.zipper")
                    Spacer()
                    ShareLink(item: file) {
                        Image(systemName: "square.and.arrow.up")
                    }.accessibilityLabel(t("مشاركة", "Share"))
                }
                .swipeActions(allowsFullSwipe: false) {
                    Button(role: .destructive) { pendingDeletion = file } label: {
                        Label(t("حذف", "Delete"), systemImage: "trash")
                    }
                }
            }
        }
        .navigationTitle(t("التحميلات", "Downloads"))
        .searchable(text: $search, prompt: Text(t("بحث", "Search")))
        .refreshable { downloads.reload() }
        .toolbar {
            Button { importer = true } label: {
                Label(t("استيراد", "Import"), systemImage: "plus")
            }
        }
        .confirmationDialog(t("حذف", "Delete"), isPresented: Binding(
            get: { pendingDeletion != nil }, set: { if !$0 { pendingDeletion = nil } }
        ), presenting: pendingDeletion) { file in
            Button(t("حذف", "Delete"), role: .destructive) { downloads.delete(file) }
        } message: { file in
            Text(file.lastPathComponent)
        }
    }

    private var settings: some View {
        Form {
            Picker(t("لغة التطبيق", "App language"), selection: $language) {
                Text(t("تلقائي", "System")).tag("")
                ForEach(Self.languages, id: \.0) { entry in Text(entry.1).tag(entry.0) }
            }
            Picker(t("المظهر", "Appearance"), selection: $theme) {
                Text(t("تلقائي", "System")).tag("system")
                Text(t("فاتح", "Light")).tag("light")
                Text(t("داكن", "Dark")).tag("dark")
            }
            Toggle(t("بدون إعلانات", "Block ads"), isOn: $blockAds)
            Toggle(t("الإشعارات", "Notifications"), isOn: $notify)
                .onChange(of: notify) { _, enabled in
                    guard enabled else { return }
                    Task {
                        let granted = try? await UNUserNotificationCenter.current()
                            .requestAuthorization(options: [.alert, .sound])
                        if granted != true { notify = false }
                    }
                }
        }
        .navigationTitle(t("الإعدادات", "Settings"))
    }
}

private struct Browser: UIViewRepresentable {
    let url: URL
    let blockAds: Bool

    func makeUIView(context: Context) -> WKWebView {
        let browser = WKWebView()
        let request = URLRequest(url: url)
        guard blockAds else {
            browser.load(request)
            return browser
        }
        let domains = ["doubleclick.net", "googlesyndication.com", "googleadservices.com",
                       "adnxs.com", "adsrvr.org", "taboola.com", "outbrain.com"]
        let rules: [[String: Any]] = [[
            "trigger": ["url-filter": ".*", "if-domain": domains.map { "*" + $0 },
                        "load-type": ["third-party"]],
            "action": ["type": "block"]
        ]]
        guard let data = try? JSONSerialization.data(withJSONObject: rules),
              let json = String(data: data, encoding: .utf8) else {
            browser.load(request)
            return browser
        }
        WKContentRuleListStore.default().compileContentRuleList(
            forIdentifier: "PSPKG.AdDomains.v1", encodedContentRuleList: json
        ) { list, _ in
            DispatchQueue.main.async {
                if let list { browser.configuration.userContentController.add(list) }
                browser.load(request)
            }
        }
        return browser
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {}
}
