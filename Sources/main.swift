import AppKit

let app = NSApplication.shared
let delegate = AppDelegate()
AppDelegate.shared = delegate
app.delegate = delegate

// Komut satırı argümanları (Finder hızlı eylemleri "open -n -a MacRAR --args --komut dosya..." ile çağırır)
let rawArgs = Array(CommandLine.arguments.dropFirst())
// macOS'un eklediği -psn_... ve "-NSDocumentRevisionsDebugMode YES" argümanlarını ayıkla
var args: [String] = []
var i = 0
while i < rawArgs.count {
    let a = rawArgs[i]
    if a.hasPrefix("-psn_") {
        i += 1
    } else if a == "-NSDocumentRevisionsDebugMode" {
        i += (i + 1 < rawArgs.count && (rawArgs[i + 1] == "YES" || rawArgs[i + 1] == "NO")) ? 2 : 1
    } else {
        args.append(a)
        i += 1
    }
}

func resolveArgPath(_ p: String) -> String {
    let expanded = (p as NSString).expandingTildeInPath
    return URL(fileURLWithPath: expanded).standardizedFileURL.path
}

let knownCommands: Set<String> = [
    "--extract-here", "--extract-folder", "--extract-to", "--test",
    "--compress", "--compress-dialog", "--set-default", "--install-quick-actions",
]

if let flagIndex = args.firstIndex(where: { knownCommands.contains($0) }) {
    let flag = args[flagIndex]
    let paths = Array(args[(flagIndex + 1)...]).map(resolveArgPath)
    switch flag {
    case "--extract-here":          delegate.pendingCommand = .extractHere(paths)
    case "--extract-folder":        delegate.pendingCommand = .extractFolder(paths)
    case "--extract-to":            delegate.pendingCommand = .extractTo(paths)
    case "--test":                  delegate.pendingCommand = .test(paths)
    case "--compress":              delegate.pendingCommand = .compress(paths)
    case "--compress-dialog":       delegate.pendingCommand = .compressDialog(paths)
    case "--set-default":           delegate.pendingCommand = .setDefault
    case "--install-quick-actions": delegate.pendingCommand = .installQuickActions
    default: break
    }
} else {
    delegate.pendingFiles = args.filter { !$0.hasPrefix("-") }.map(resolveArgPath)
}

app.run()
