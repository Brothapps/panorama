import AppKit
import SwiftUI

/// What can be done with a file or folder. The map, the lists and the trail all show this same menu.
struct ItemAction: Identifiable {
    let id: String, run: @MainActor () -> Void; var destructive = false
}

extension AppModel {
    /// In groups, with a line between them.
    func actions(_ n: Int) -> [[ItemAction]] {
        guard let t = tree, n < t.count else { return [] }
        // The menu may stay open while the map is replaced: then the number means another file
        func act(_ s: String, destructive: Bool = false, _ f: @escaping @MainActor (AppModel) -> Void) -> ItemAction {
            ItemAction(id: s, run: { [weak self, weak t] in guard let self, let t, self.tree === t else { return }; f(self) }, destructive: destructive)
        }
        // One of several ticked: the menu is for all of them
        let k = marks.count; if k > 1, marked.contains(n) { return [[act(L("Mostra al Finder")) { $0.revealMarked() }, act(L("Copia els camins")) { $0.copyMarked() }, act(L("Pregunta a la IA")) { $0.askAbout(n) }], [act(L("Mou \(formatCount(k)) elements a la Paperera"), destructive: true) { $0.trashMarked() }]] }
        var o: [[ItemAction]] = []
        if !t.isDir(n) { o.append([act(L("Obre")) { $0.openTarget(n) }, act(L("Vista Ràpida")) { $0.preview(n) }]) }
        else if n != here || flying { o.append([act(L("Entra a la carpeta")) { m in if m.flying { m.view?.dive.target = n; m.view?.window?.makeFirstResponder(m.view) } else { m.query = ""; m.folders = true; m.enter(n) } }]) }
        o.append([act(L("Mostra al Finder")) { $0.reveal(n) }, act(L("Copia el camí")) { _ in NSPasteboard.general.clearContents(); NSPasteboard.general.setString(t.path(n), forType: .string) }, act(L("Pregunta a la IA")) { $0.askAbout(n) }])
        // Never the folder being shown, nor one that holds it
        if n != 0, !t.contains(n, here), !Self.isProtected(t.path(n)) { o.append([act(L("Mou a la Paperera"), destructive: true) { $0.trash(n) }]) }
        return o
    }
    /// The same menu for the map, which is not SwiftUI.
    func menu(_ n: Int) -> NSMenu {
        let m = NSMenu()
        for (i, g) in actions(n).enumerated() {
            if i > 0 { m.addItem(.separator()) }
            for a in g { let r = Runner(a.run), it = NSMenuItem(title: a.id, action: #selector(Runner.go), keyEquivalent: ""); it.target = r; it.representedObject = r; m.addItem(it) }      // the item keeps its target alive
        }
        return m
    }
}
@MainActor private final class Runner: NSObject {
    let f: @MainActor () -> Void; init(_ f: @escaping @MainActor () -> Void) { self.f = f }
    @objc func go() { f() }
}

struct ItemMenu: View {
    @ObservedObject var m: AppModel; let n: Int      // what is ticked changes the menu
    var body: some View {
        let g = m.actions(n)
        ForEach(g.indices, id: \.self) { i in
            if i > 0 { Divider() }
            ForEach(g[i]) { a in Button(a.id, role: a.destructive ? .destructive : nil, action: a.run) }
        }
    }
}
