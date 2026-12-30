import SwiftUI

struct AskPanel: View {
    @ObservedObject var m: AppModel; @ObservedObject var a: Ask; @FocusState private var typing: Bool
    static let wide: CGFloat = 372
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 8) {
                VStack(alignment: .leading, spacing: 2) { Text("Pregunta a la IA").font(.system(size: 12, weight: .medium)).foregroundStyle(.white.opacity(0.65)); Text(a.title).font(.system(size: 15, weight: .semibold)).lineLimit(2).truncationMode(.middle) }; Spacer(minLength: 0)
                Button { shut() } label: { Image(systemName: "xmark").font(.system(size: 11, weight: .bold)).foregroundStyle(.white.opacity(0.75)).frame(width: 28, height: 28).background(.white.opacity(0.09), in: Circle()).contentShape(Circle()) }.buttonStyle(.plain).accessibilityLabel(L("Tanca")).help(L("Tanca")).spot("ask-close")
            }.padding(.bottom, 10)
            if a.turns.isEmpty { starters; Spacer(minLength: 0) } else { talk }
            if offers { letRead.padding(.top, 10) }
            field.padding(.top, 10)
            foot.padding(.top, 9)
        }.padding(16).frame(width: Self.wide).frame(maxHeight: .infinity).glass(22).background(Color(red: 0.05, green: 0.06, blue: 0.095), in: RoundedRectangle(cornerRadius: 22, style: .continuous)).onAppear { typing = true }
    }
    private func shut() { a.close(); m.view?.window?.makeFirstResponder(m.view) }

    private var starters: some View {
        VStack(alignment: .leading, spacing: 7) { ForEach(Array([L("Què és i el puc esborrar?"), L("Què passaria si l'esborrés?"), L("De quina app o projecte és?")].enumerated()), id: \.offset) { i, q in
            Button { a.ask(q) } label: { Text(q).font(.system(size: 13, weight: .medium)).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 14).frame(minHeight: 38).background(.white.opacity(0.09), in: RoundedRectangle(cornerRadius: 19, style: .continuous)).contentShape(Rectangle()) }.buttonStyle(.plain).spot("ask-start\(i)")
        } }
    }
    private var talk: some View {
        ScrollViewReader { sv in
            ScrollView { VStack(alignment: .leading, spacing: 14) { ForEach(a.turns) { bubble($0) }; Color.clear.frame(height: 1).id("end") } }.scrollIndicators(.never)
                .onChange(of: a.turns.last?.text) { sv.scrollTo("end", anchor: .bottom) }.onChange(of: a.turns.count) { sv.scrollTo("end", anchor: .bottom) }
        }.frame(maxHeight: .infinity)
    }
    @ViewBuilder private func bubble(_ t: Ask.Turn) -> some View {
        if t.mine { Text(t.text).font(.system(size: 13)).padding(.horizontal, 13).padding(.vertical, 8).background(.white.opacity(0.13), in: RoundedRectangle(cornerRadius: 16, style: .continuous)).frame(maxWidth: .infinity, alignment: .trailing).padding(.leading, 40) }
        else { VStack(alignment: .leading, spacing: 7) {
            if let v = t.verdict { HStack(spacing: 6) { Image(systemName: v.icon).foregroundStyle(Color(Heat.ramp[v.tint])); Text(v.title) }.font(.system(size: 14, weight: .semibold)).accessibilityElement(children: .combine) }
            if t.text.isEmpty, a.busy { HStack(spacing: 8) { ProgressView().controlSize(.small); Text("Pensant…").font(.system(size: 13)).foregroundStyle(.white.opacity(0.65)) } }
            else if !t.text.isEmpty { Text(Self.rich(t.text)).font(.system(size: 13)).lineSpacing(2.5).foregroundStyle(.white.opacity(t.trouble ? 0.75 : 0.93)).textSelection(.enabled).fixedSize(horizontal: false, vertical: true) }
            if let b = t.by, !t.text.isEmpty { Text(verbatim: b.name).font(.system(size: 11)).foregroundStyle(.white.opacity(0.5)) }
        }.frame(maxWidth: .infinity, alignment: .leading) }
    }
    /// Bold and nothing else: a link written by a file name could take the person anywhere.
    static func rich(_ s: String) -> AttributedString {
        let l = s.split(separator: "\n", omittingEmptySubsequences: false).map { $0.hasPrefix("- ") || $0.hasPrefix("* ") ? "• " + $0.dropFirst(2) : String($0) }.joined(separator: "\n")
        var o = (try? AttributedString(markdown: l, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(l); o.link = nil; return o
    }

    private var offers: Bool { !a.busy && !a.readable.isEmpty && a.allowed.isEmpty && a.turns.contains { !$0.mine && !$0.trouble } }
    private var letRead: some View {
        let one = a.readable.count == 1 ? (a.readable[0] as NSString).lastPathComponent : nil, asked = a.turns.last { !$0.mine }?.wants == true
        return Button { a.allow() } label: { HStack(spacing: 8) { Image(systemName: "doc.text.magnifyingglass"); Text(one.map { L("Deixa-li llegir «\($0)»") } ?? L("Deixa-li llegir \(formatCount(a.readable.count)) fitxers")).lineLimit(1).truncationMode(.middle); Spacer(minLength: 0) }
            .font(.system(size: 13, weight: .semibold)).padding(.horizontal, 14).frame(height: 38).foregroundStyle(asked ? AnyShapeStyle(.black.opacity(0.85)) : AnyShapeStyle(.white.opacity(0.9))).background(asked ? AnyShapeStyle(.tint) : AnyShapeStyle(.white.opacity(0.09)), in: Capsule()).contentShape(Capsule()) }
            .buttonStyle(.plain).help(a.readable.map(Dossier.short).joined(separator: "\n")).spot("ask-read")
    }
    private var field: some View {
        HStack(alignment: .bottom, spacing: 8) {
            TextField(L("Pregunta el que vulguis"), text: $a.draft, axis: .vertical).textFieldStyle(.plain).font(.system(size: 13)).lineLimit(1...5).focused($typing).onSubmit { a.ask(a.draft) }.onExitCommand { shut() }.padding(.vertical, 9).spot("ask-field")
            Button { a.busy ? a.stop() : a.ask(a.draft) } label: { Image(systemName: a.busy ? "stop.fill" : "arrow.up").font(.system(size: 12, weight: .bold)).foregroundStyle(.black.opacity(0.85)).frame(width: 26, height: 26).background(.tint, in: Circle()).contentShape(Circle()) }
                .buttonStyle(.plain).disabled(!a.busy && a.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty).opacity(!a.busy && a.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? 0.35 : 1).accessibilityLabel(a.busy ? L("Atura") : L("Envia")).padding(.bottom, 5).spot("ask-send")
        }.padding(.leading, 14).padding(.trailing, 6).background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }
    private var foot: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 10) { who; Spacer(minLength: 0)
                if let t = m.tree, a.tree === t, !a.nodes.isEmpty, !a.nodes.contains(where: { AppModel.isProtected(t.path($0)) }) { Button { m.trashMarked(a.nodes) } label: { Label(L("Esborra…"), systemImage: "trash").font(.system(size: 12, weight: .medium)).contentShape(Rectangle()) }.buttonStyle(.plain).foregroundStyle(.white.opacity(0.8)).help(L("Mou a la Paperera")).spot("ask-trash") } }
            Text(privacy + " " + L("La IA es pot equivocar.")).font(.system(size: 11)).foregroundStyle(.white.opacity(0.55)).fixedSize(horizontal: false, vertical: true)
        }
    }
    private var privacy: String {
        if a.choice.local { return L("Ollama respon des d'aquest Mac: no en surt res.") }
        return a.allowed.isEmpty ? L("\(a.choice.name) rep els noms, les rutes, les mides i les dates, però no el contingut.") : L("\(a.choice.name) rep també el contingut dels fitxers que li has deixat llegir.")
    }
    private var who: some View {
        Menu {
            row(L("Claude o Codex"), .both, !a.installed.isDisjoint(with: [.claude, .codex])); Divider()
            ForEach([Brain.claude, .codex, .gemini]) { b in row(b.name, .one(b), a.installed.contains(b)) }
            if a.models.isEmpty { row(Brain.ollama.name, .one(.ollama), a.installed.contains(.ollama)) } else { ForEach(a.models, id: \.self) { x in row(Ask.Choice.one(.ollama, x).name, .one(.ollama, x), true) } }
        } label: { Text(a.choice.name).font(.system(size: 12, weight: .medium)) }.menuStyle(.borderlessButton).fixedSize().help(L("Qui respon")).spot("ask-who")
    }
    private func row(_ s: String, _ c: Ask.Choice, _ here: Bool) -> some View {
        Toggle(here ? s : L("\(s) (no instal·lat)"), isOn: Binding { a.choice == c } set: { _ in a.choose(c) }).disabled(!here)
    }
}
