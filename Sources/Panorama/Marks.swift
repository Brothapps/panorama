import SwiftUI

/// The top of a list: ticks everything in it, or lets go of it all.
struct MarkAll: View {
    @ObservedObject var m: AppModel; let list: [Int]
    var body: some View {
        let n = m.marks.count, all = n > 0 && n == list.count
        Button { m.markAll(!all) } label: { HStack(spacing: 4) {
            Check.Mark(on: all, some: n > 0)
            Text(n == 0 ? L("Tots") : n == 1 ? L("1 triat · \(formatBytes(m.markedBytes))") : L("\(formatCount(n)) triats · \(formatBytes(m.markedBytes))")).font(.system(size: 12.5, weight: .medium).monospacedDigit()).foregroundStyle(.white.opacity(n == 0 ? 0.65 : 0.95)); Spacer(minLength: 0)
        }.contentShape(Rectangle()) }.buttonStyle(.plain).accessibilityLabel(L("Tots")).accessibilityValue(all ? L("Triat") : L("No triat")).spot("mark-all")
    }
}
/// The tick of one row.
struct MarkOne: View {
    @ObservedObject var m: AppModel; let n: Int, name: String
    var body: some View { let on = m.marked.contains(n); Check(on: on, some: false) { m.mark(n) }.accessibilityLabel(name).accessibilityValue(on ? L("Triat") : L("No triat")).spot("mark\(n)") }
}
/// What can be done with everything that is ticked.
struct MarkBar: View {
    @ObservedObject var m: AppModel
    var body: some View {
        VStack(spacing: 9) { Divider().opacity(0.5)
            HStack(spacing: 6) {
                OrbButton(icon: "folder.fill", tint: 3, title: "Finder", size: 38) { m.revealMarked() }.help(L("Mostra al Finder")).spot("marks-finder")
                OrbButton(icon: "doc.on.doc.fill", tint: 1, title: L("Copia"), size: 38) { m.copyMarked() }.help(m.marks.count == 1 ? L("Copia el camí") : L("Copia els camins")).spot("marks-copy")
                OrbButton(icon: "questionmark.bubble.fill", tint: 2, title: L("Pregunta"), size: 38) { m.askAbout() }.help(L("Pregunta a la IA")).spot("marks-ask")
                OrbButton(icon: "trash.fill", tint: 5, title: L("Esborra"), size: 38) { m.trashMarked() }.help(L("Mou a la Paperera")).disabled(m.binning).spot("marks-trash")
            } }
    }
}
