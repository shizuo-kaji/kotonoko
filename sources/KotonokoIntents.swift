//	KotonokoIntents.swift
//	kotonoko
//
//	ショートカット App から使える操作 (macOS 13 以降).
//	「コトノコで調べる」: 語を引いて本文をテキストで返す.
//	「コトノコで表示」: コトノコの窓で語を引く.
//

import AppIntents
import AppKit

/// Objective-C の ToolsController を呼ぶ (ブリッジヘッダーを使わないため実行時に探す)
@MainActor
private func toolsController() -> NSObject? {
	guard let cls = NSClassFromString("ToolsController") as? NSObject.Type else { return nil }
	return cls.perform(NSSelectorFromString("sharedController"))?.takeUnretainedValue() as? NSObject
}

@available(macOS 13.0, *)
struct LookUpWordIntent: AppIntent {
	static var title: LocalizedStringResource = "Look Up in Kotonoko"
	static var description = IntentDescription("Looks up a word in the current dictionary of Kotonoko and returns the entries as text.")
	static var openAppWhenRun: Bool = true

	@Parameter(title: "Word")
	var word: String

	static var parameterSummary: some ParameterSummary {
		Summary("Look up \(\.$word) in Kotonoko")
	}

	@MainActor
	func perform() async throws -> some IntentResult & ReturnsValue<String> {
		// 起動直後は辞書を読み終えるまで待つ (最大 20 秒)
		var text = ""
		for _ in 0..<40 {
			if let tools = toolsController(),
			   let result = tools.perform(NSSelectorFromString("plainDefinitionForWord:"), with: word)?.takeUnretainedValue() as? String {
				text = result
				if !text.isEmpty { break }
			}
			try await Task.sleep(nanoseconds: 500_000_000)
		}
		return .result(value: text)
	}
}

@available(macOS 13.0, *)
struct ShowWordIntent: AppIntent {
	static var title: LocalizedStringResource = "Show in Kotonoko"
	static var description = IntentDescription("Opens Kotonoko and looks up a word in its window.")
	static var openAppWhenRun: Bool = true

	@Parameter(title: "Word")
	var word: String

	static var parameterSummary: some ParameterSummary {
		Summary("Show \(\.$word) in Kotonoko")
	}

	@MainActor
	func perform() async throws -> some IntentResult {
		var components = URLComponents()
		components.scheme = "kotonoko"
		components.host = "search"
		components.queryItems = [URLQueryItem(name: "q", value: word)]
		if let url = components.url, let tools = toolsController() {
			tools.perform(NSSelectorFromString("handleKotonokoURL:"), with: url)
		}
		return .result()
	}
}

@available(macOS 13.0, *)
struct KotonokoShortcuts: AppShortcutsProvider {
	static var appShortcuts: [AppShortcut] {
		AppShortcut(intent: ShowWordIntent(), phrases: ["Look up a word in \(.applicationName)"])
	}
}
