import PirikuraCore
import SwiftUI

/// The postcard (owner decision): one framed shot with a greeting, hagaki or 4×6, the theme's frame, and an optional
/// address back for hagaki. Address details are typed on the phone and never leave it.
struct PostcardView: View {
    let controller: SessionController
    let shot: Int
    let greeting: String
    let frameColour: Color
    @Environment(\.themePack) private var theme

    var body: some View {
        GeometryReader { box in
            let w = box.size.width, h = box.size.height
            ZStack(alignment: .topLeading) {
                LinearGradient(colors: [.white, theme.backgroundStops.first ?? .white], startPoint: .top, endPoint: .bottom)
                RoundedRectangle(cornerRadius: w * 0.03).fill(frameColour)
                    .frame(width: w * 0.9, height: h * 0.9).offset(x: w * 0.05, y: h * 0.05)
                ShotCanvas(photo: controller.photo(shot), items: controller.items(on: shot), images: controller.images,
                           names: controller.names, fill: true)
                    .frame(width: w * 0.84, height: h * 0.69)
                    .clipped()
                    .clipShape(RoundedRectangle(cornerRadius: w * 0.02))
                    .overlay(RoundedRectangle(cornerRadius: w * 0.02).strokeBorder(.white, lineWidth: w * 0.008))
                    .offset(x: w * 0.08, y: h * 0.07)
                LetteringView(text: greeting, style: "outline", size: w * 0.075, theme: theme)
                    .frame(width: w * 0.88, height: h * 0.12)
                    .offset(x: w * 0.06, y: h * 0.79)
            }
        }
    }
}

/// The address side of a hagaki (boards "Address side"): postal-code boxes, a stamp box and address lines, with the
/// name and address typed on the phone. Drawn for printing and for the on-screen preview.
struct PostcardBack: View {
    let name: String
    let address: String
    /// Up to seven digits, written into the postal-code boxes.
    var postalCode: String = ""

    var body: some View {
        GeometryReader { box in
            let w = box.size.width, h = box.size.height
            let red = Color(hex: 0xC8283C)
            let line = red.opacity(0.4)
            ZStack(alignment: .topLeading) {
                Color(hex: 0xFFFDF8)
                let digits = Array(PostalCodeBoxes.digits(postalCode))
                HStack(spacing: w * 0.012) {
                    ForEach(0..<7, id: \.self) { k in
                        Rectangle().strokeBorder(red, lineWidth: max(1, w * 0.004)).frame(width: w * 0.06, height: h * 0.055)
                            .overlay(Text(verbatim: k < digits.count ? String(digits[k]) : "")
                                .font(.system(size: w * 0.045, weight: .semibold, design: .rounded)))
                            .padding(.leading, k == 3 ? w * 0.02 : 0)
                    }
                }
                .offset(x: w * 0.08, y: h * 0.05)
                Rectangle().strokeBorder(red, style: StrokeStyle(lineWidth: max(1, w * 0.004), dash: [w * 0.015, w * 0.01]))
                    .frame(width: w * 0.22, height: w * 0.293)
                    .overlay(Text("pk.postcard.stamp").font(.system(size: w * 0.035, weight: .bold)).foregroundStyle(red))
                    .offset(x: w * 0.71, y: h * 0.04)
                // Address lines on the right, the sender's two short lines bottom left.
                ForEach([0.30, 0.42, 0.54, 0.66], id: \.self) { y in
                    Rectangle().fill(line).frame(width: w * 0.4, height: max(1, w * 0.003)).offset(x: w * 0.52, y: h * y)
                }
                ForEach([0.74, 0.82], id: \.self) { y in
                    Rectangle().fill(line).frame(width: w * 0.4, height: max(1, w * 0.003)).offset(x: w * 0.08, y: h * y)
                }
                Text(verbatim: address).font(.system(size: w * 0.04)).lineSpacing(h * 0.12 - w * 0.048)
                    .frame(width: w * 0.4, height: h * 0.36, alignment: .topLeading)
                    .offset(x: w * 0.52, y: h * 0.255)
                Text(verbatim: name).font(.system(size: w * 0.065, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.5)
                    .frame(width: w * 0.4, alignment: .leading)
                    .offset(x: w * 0.52, y: h * 0.67)
            }
            .foregroundStyle(.black)
        }
        .accessibilityElement()
        .accessibilityLabel(Text("pk.postcard.addressSide"))
    }
}

/// Postcard step after rakugaki (boards "Size, frame and back"): greeting, size, frame colour and the optional address
/// back with an on-screen preview of the address side, then Print or Send as e-card. Also used for Add a postcard at
/// the reveal, for any shot.
struct PostcardDesigner: View {
    let controller: SessionController
    /// The shot on the card; nil is the session's one shot.
    var shot: Int? = nil
    /// What Print and Send as e-card do; nil is the postcard session's reveal.
    var finish: ((PostcardChoice, _ print: Bool) -> Void)? = nil
    @Environment(\.themePack) private var theme
    @State private var greeting = ""
    @State private var size: PostcardSize = .hagaki
    @State private var frame = 0
    @State private var addressBack = false
    @State private var name = ""
    @State private var address = ""
    @State private var postalCode = ""
    @State private var showingBack = false
    @State private var editingAddress = false

    private var greetings: [String] { PostcardGreetings.options(theme: theme) }
    private var frameColours: [Color] { [theme.pop, theme.pop2, Color(hex: 0xFFD23F), .white] }
    private var chosenGreeting: String { greeting.isEmpty ? (controller.postcardGreeting ?? greetings.first ?? "") : greeting }
    private var hasBack: Bool { addressBack && size.hasAddressBack }

    var body: some View {
        // Golden rule: the card takes every point the controls leave free.
        VStack(spacing: PKSpace.s) {
            Group {
                if showingBack && hasBack {
                    PostcardBack(name: name, address: address, postalCode: postalCode)
                        .clipShape(RoundedRectangle(cornerRadius: PKRadius.xs))
                } else {
                    PostcardView(controller: controller, shot: shot ?? controller.shotIndices.first ?? 0, greeting: chosenGreeting,
                                 frameColour: frameColours[frame])
                }
            }
            .aspectRatio(size == .hagaki ? 100.0 / 148.0 : 2.0 / 3.0, contentMode: .fit)
            .shadow(radius: 8)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .layoutPriority(1)
            .onTapGesture { if hasBack { withAnimation { showingBack.toggle() } } }
            if hasBack {
                Picker("pk.postcard.side", selection: $showingBack) {
                    Text("pk.postcard.front").tag(false)
                    Text("pk.postcard.addressSide").tag(true)
                }
                .adaptiveSegmented()
            }
            // Board "Size, frame and back": one glass panel at the bottom with the greeting, Size, Frame and the address
            // back, then Print : Send as e-card (1 : 1.3).
            VStack(alignment: .leading, spacing: PKSpace.xs) {
                PKSectionLabel("pk.greet.title")
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: PKSpace.xxs) { ForEach(greetings, id: \.self) { g in
                        Button(g) { greeting = g; showingBack = false }.buttonStyle(PKChipStyle(selected: chosenGreeting == g))
                    } }
                }
                .fixedSize(horizontal: false, vertical: true)
                TextField("pk.greet.custom", text: $greeting).pkField()
                PKSectionLabel("pk.postcard.size")
                Picker("pk.postcard.size", selection: $size) {
                    Text("pk.postcard.hagakiShort").tag(PostcardSize.hagaki)
                    Text(verbatim: "4×6 in").tag(PostcardSize.fourBySix)
                }
                .adaptiveSegmented()
                PKSectionLabel("pk.postcard.frame")
                HStack(spacing: PKSpace.xs) {
                    ForEach(frameColours.indices, id: \.self) { k in
                        Button { frame = k; showingBack = false } label: {
                            RoundedRectangle(cornerRadius: PKRadius.xs, style: .continuous).fill(frameColours[k])
                                .frame(maxWidth: .infinity).frame(height: 28)
                                .overlay(RoundedRectangle(cornerRadius: PKRadius.xs, style: .continuous)
                                    .strokeBorder(frame == k ? theme.ink : theme.chipSoft, lineWidth: frame == k ? 2.5 : 1))
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(Text("pk.postcard.frame"))
                        .accessibilityAddTraits(frame == k ? .isSelected : [])
                    }
                }
                if size.hasAddressBack {
                    Button { editingAddress = true } label: {
                        Label(addressBack ? "pk.postcard.addressBackOn" : "pk.postcard.addressBack", systemImage: "envelope")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.pkSecondary)
                    .controlSize(.small)
                }
                PKSplitRow {
                    Button { done(print: true) } label: { Label("pk.print", glyph: "⎙").frame(maxWidth: .infinity) }
                        .buttonStyle(.pkSecondary)
                        .accessibilityIdentifier("postcard.print")
                    Button { done(print: false) } label: { Label("pk.postcard.sendEcard", systemImage: "paperplane").frame(maxWidth: .infinity) }
                        .buttonStyle(.pkPrimary)
                        .accessibilityIdentifier("postcard.ecard")
                }
            }
            .pkPanel(padding: PKSpace.s, radius: PKRadius.l)
        }
        .padding(.horizontal, PKSpace.s)
        .padding(.vertical, PKSpace.xs)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear { if greeting.isEmpty, let picked = controller.postcardGreeting { greeting = picked } }
        .sheet(isPresented: $editingAddress) { Group {
            NavigationStack { Group {
                Form {
                    Toggle("pk.postcard.addressBack", isOn: $addressBack)
                    if addressBack {
                        PostcardBack(name: name, address: address, postalCode: postalCode)
                            .aspectRatio(100.0 / 148.0, contentMode: .fit)
                            .frame(maxHeight: 220)
                            .frame(maxWidth: .infinity)
                            .listRowBackground(Color.clear)
                        PostalCodeBoxes(code: $postalCode)
                        TextField("pk.postcard.name", text: $name)
                        TextField("pk.postcard.address", text: $address, axis: .vertical)
                    }
                    Text("pk.postcard.addressPrivate").pkFont(.caption)
                }
                .purikuraForm()
                .navigationTitle(Text("pk.postcard.addressSideTitle")).navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("pk.done") { editingAddress = false; if hasBack { showingBack = true } } } }
            }.pkBackdrop() }
            .presentationDetents([.large])
        }.pkSheet(theme) }
    }

    private func done(print: Bool) {
        let choice = PostcardChoice(size: size, greeting: chosenGreeting, frame: frame,
                                    back: hasBack ? (name, address, PostalCodeBoxes.digits(postalCode)) : nil, shot: shot)
        if let finish {
            finish(choice, print)
        } else {
            controller.printWhenRevealed = print
            controller.choosePostcard(choice)
        }
    }
}

/// Quick Postcard mode (boards "Quick Postcard mode"): Solo, start a booth or join one; one pose, one shot. With
/// friends, the booth runs as usual and the postcard is made with Add a postcard at the reveal.
struct PostcardStartView: View {
    let solo: () -> Void
    var start: (() -> Void)? = nil
    var join: (() -> Void)? = nil
    let close: () -> Void
    @Environment(\.themePack) private var theme

    var body: some View {
        ZStack {
            theme.background.ignoresSafeArea()
            ThemeDecor(pack: theme, opacity: 0.5).ignoresSafeArea()
            // Board "Quick Postcard mode": the title at the top, three option cards straight under it (Solo ringed),
            // then the note.
            VStack(spacing: PKSpace.s) {
                HStack {
                    Spacer()
                    Button(action: close) { Label("pk.close", glyph: "✕") }
                        .buttonStyle(.pkSecondary)
                        .controlSize(.small)
                        .accessibilityLabel(Text("pk.close"))
                }
                Label("pk.postcard", glyph: "✉︎").pkFont(.title)
                    .accessibilityAddTraits(.isHeader)
                    .padding(.bottom, PKSpace.xs)
                Button(action: solo) { Label("pk.solo", glyph: "🙋").frame(maxWidth: .infinity, minHeight: 44) }
                    .buttonStyle(PKButtonStyle(.secondary, radius: PKRadius.m))
                    .overlay(RoundedRectangle(cornerRadius: PKRadius.m, style: .continuous).strokeBorder(theme.pop, lineWidth: 2.5)
                        .allowsHitTesting(false))
                    .accessibilityIdentifier("postcard.solo")
                Button { start?() } label: { Label("pk.startBooth", glyph: "✨").frame(maxWidth: .infinity, minHeight: 44) }
                    .buttonStyle(PKButtonStyle(.secondary, radius: PKRadius.m))
                    .disabled(start == nil)
                    .accessibilityIdentifier("postcard.start")
                Button { join?() } label: { Label("pk.joinBooth", glyph: "🔗").frame(maxWidth: .infinity, minHeight: 44) }
                    .buttonStyle(PKButtonStyle(.secondary, radius: PKRadius.m))
                    .disabled(join == nil)
                    .accessibilityIdentifier("postcard.join")
                Text("pk.postcard.boothNote").pkFont(.caption).pkSecondaryInk().multilineTextAlignment(.center)
                Text("pk.postcard.startHint").pkFont(.caption).pkSecondaryInk().multilineTextAlignment(.center)
                Spacer(minLength: 0)
            }
            .frame(maxWidth: 520)
            .padding(.horizontal, PKSpace.m)
            .padding(.vertical, PKSpace.xs)
        }
    }
}

/// The greetings on offer: nengajo greetings in the New Year theme and in any theme from December to January.
enum PostcardGreetings {
    static func isNewYearSeason(_ date: Date = .now) -> Bool {
        let month = Calendar.current.component(.month, from: date)
        return month == 12 || month == 1
    }

    static func options(theme: ThemePack, date: Date = .now) -> [String] {
        let base = [String(localized: "pk.greet.thanks"), String(localized: "pk.greet.birthday"), String(localized: "pk.greet.miss")]
        guard theme == .newYear || isNewYearSeason(date) else { return base }
        return [String(localized: "pk.greet.newYear"), String(localized: "pk.greet.nengajo"), String(localized: "pk.greet.akeome")] + base
    }
}

/// The greeting tool in rakugaki (boards "Decorate and greet"): pick a greeting or type your own; it shows on the
/// frame while you decorate and carries into the postcard designer.
struct GreetingPicker: View {
    let controller: SessionController
    @Environment(\.dismiss) private var dismiss
    @Environment(\.themePack) private var theme
    @State private var custom = ""

    var body: some View {
        NavigationStack { Group {
            VStack(alignment: .leading, spacing: PKSpace.s) {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 140), spacing: 8)], spacing: 8) {
                    ForEach(PostcardGreetings.options(theme: theme), id: \.self) { g in
                        Button { pick(g) } label: {
                            Text(verbatim: g).pkFont(.bodyStrong).lineLimit(2).minimumScaleFactor(0.8)
                                .frame(maxWidth: .infinity, minHeight: 40)
                        }
                        .buttonStyle(PKChipStyle(selected: controller.postcardGreeting == g))
                        .accessibilityAddTraits(controller.postcardGreeting == g ? .isSelected : [])
                    }
                }
                HStack {
                    TextField("pk.greet.custom", text: $custom).pkField()
                        .onSubmit { if !custom.isEmpty { pick(custom) } }
                    Button("pk.done") { if !custom.isEmpty { pick(custom) } else { dismiss() } }
                        .buttonStyle(.pkPrimary)
                }
                Text(LocalizedStringKey(PostcardGreetings.isNewYearSeason() || theme == .newYear ? "pk.greet.nengajoHint" : "pk.greet.hint"))
                    .pkFont(.caption).pkSecondaryInk()
                Spacer(minLength: 0)
            }
            .padding()
            .navigationTitle(Text("pk.greet.title")).navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("pk.close") { dismiss() } } }
        }.pkBackdrop() }
        .presentationDetents([.medium])
    }

    private func pick(_ greeting: String) {
        controller.postcardGreeting = String(greeting.prefix(30))
        dismiss()
    }
}

struct PostcardChoice {
    let size: PostcardSize
    let greeting: String
    let frame: Int
    let back: (name: String, address: String, postalCode: String)?
    /// The shot on the card; nil is the session's first shot.
    var shot: Int? = nil
}

/// Add a postcard at the reveal (boards "Add a postcard to a session"): pick the shot, design the card, then send it
/// as an e-card, save or print it. The sheet itself is unchanged.
struct AddPostcardFlow: View {
    let controller: SessionController
    @Environment(\.dismiss) private var dismiss
    @Environment(\.themePack) private var theme
    @State private var shot: Int?
    @State private var designing = false
    @State private var made: MadePostcard?

    private var chosen: Int { shot ?? controller.shotIndices.first ?? 0 }

    var body: some View {
        NavigationStack { Group {
            Group {
                if let made {
                    PostcardShareView(front: made.front, back: made.back, size: made.size, theme: controller.theme,
                                      printNow: made.printNow)
                } else if designing {
                    PostcardDesigner(controller: controller, shot: chosen) { choice, print in
                        guard let front = controller.renderPostcard(choice) else { return }
                        made = MadePostcard(front: front, back: SessionController.renderBack(choice), size: choice.size,
                                            printNow: print)
                    }
                } else {
                    pick
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(theme.background.ignoresSafeArea())
            .navigationTitle(Text("pk.postcard")).navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("pk.close") { dismiss() } } }
        }.pkBackdrop() }
    }

    private var pick: some View {
        VStack(spacing: PKSpace.s) {
            // Board "Add a postcard to a session": title, the shots four across, the card, then Just the sheet : Add a
            // postcard (1 : 1.3) in a glass panel at the bottom.
            Text("pk.postcard.addTitle").pkFont(.headline).multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
                .accessibilityAddTraits(.isHeader)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 7), count: 4), spacing: 7) {
                ForEach(controller.shotIndices, id: \.self) { index in
                    Button { shot = index } label: {
                        ShotCanvas(photo: controller.photo(index), items: controller.items(on: index), images: controller.images)
                            .aspectRatio(ShotCanvas.aspect, contentMode: .fit)
                            .clipShape(RoundedRectangle(cornerRadius: PKRadius.xs))
                            .overlay(RoundedRectangle(cornerRadius: PKRadius.xs)
                                .strokeBorder(chosen == index ? theme.pop : .white, lineWidth: chosen == index ? 3 : 1.5))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Text("pk.canvas \(index + 1)"))
                    .accessibilityAddTraits(chosen == index ? .isSelected : [])
                }
            }
            PostcardView(controller: controller, shot: chosen,
                         greeting: controller.postcardGreeting ?? PostcardGreetings.options(theme: theme).first ?? "",
                         frameColour: theme.pop)
                .aspectRatio(2.0 / 3.0, contentMode: .fit)
                .shadow(radius: 8)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .layoutPriority(1)
            PKSplitRow {
                Button { dismiss() } label: { Text("pk.postcard.justSheet").frame(maxWidth: .infinity) }
                    .buttonStyle(.pkSecondary)
                Button { designing = true } label: { Text("pk.postcard.add").frame(maxWidth: .infinity) }
                    .buttonStyle(.pkPrimary)
                    .accessibilityIdentifier("postcard.add")
            }
            .pkPanel(padding: PKSpace.s, radius: PKRadius.l)
        }
        .padding(.horizontal, PKSpace.s)
        .padding(.vertical, PKSpace.xs)
    }
}

private struct MadePostcard {
    let front: UIImage
    let back: UIImage?
    let size: PostcardSize
    let printNow: Bool
}

/// Send as an e-card (boards "Send as an e-card"): Instagram Story, LINE and Messages in one tap; Save; More; Print.
struct PostcardShareView: View {
    let front: UIImage
    let back: UIImage?
    let size: PostcardSize
    let theme: ThemePack
    var printNow = false
    @Environment(\.openURL) private var openURL
    @State private var sharing: [Any]?
    @State private var texting = false
    @State private var lineNote = false
    @State private var printing = false
    @State private var askingPhotos = false
    @State private var note: LocalizedStringKey?
    @State private var photosDenied = false
    @State private var opened = false

    var body: some View {
        VStack(spacing: PKSpace.s) {
            Image(uiImage: front).resizable().scaledToFit()
                .shadow(radius: 8)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .layoutPriority(1)
            // Board "Send as an e-card": the card, an e-card panel (Story, LINE, Messages), Save full width, then More
            // and Print side by side.
            if let note { PKBanner(note, systemImage: "checkmark.circle.fill") }
            VStack(alignment: .leading, spacing: PKSpace.xs) {
                Text("pk.postcard.sendEcard").pkFont(.label)
                HStack(spacing: PKSpace.xs) {
                    Button {
                        let story = SessionController.renderShare(front, size: .story, theme: theme)
                        if !QuickShare.instagramStory(story) { sharing = [story] }
                    } label: { Label("pk.share.story", systemImage: "camera.circle.fill").frame(maxWidth: .infinity) }
                    Button { if QuickShare.line(front) { lineNote = true } else { sharing = [front] } } label: {
                        Label("pk.share.line", systemImage: "bubble.left.fill").frame(maxWidth: .infinity)
                    }
                    Button { if QuickShare.canText { texting = true } else { sharing = [front] } } label: {
                        Label("pk.share.messages", systemImage: "message.fill").frame(maxWidth: .infinity)
                    }
                }
                .buttonStyle(.pkSecondary)
                .labelStyle(StackedLabelStyle())
                if lineNote { Text("pk.share.linePaste").pkFont(.caption).pkSecondaryInk() }
            }
            .pkPanel(padding: PKSpace.s, radius: PKRadius.m)
            Button { if PhotosAsk.needed { askingPhotos = true } else { Task { await save() } } } label: {
                Label("pk.save", glyph: "⤓").frame(maxWidth: .infinity)
            }
            .buttonStyle(.pkPrimary)
            .accessibilityIdentifier("ecard.save")
            HStack(spacing: PKSpace.xs) {
                Button { sharing = [front] } label: { Label("pk.share.more", glyph: "⇪").frame(maxWidth: .infinity) }
                Button { printing = true } label: { Label("pk.print", glyph: "⎙").frame(maxWidth: .infinity) }
            }
            .buttonStyle(.pkSecondary)
        }
        .padding(.horizontal, PKSpace.s)
        .padding(.vertical, PKSpace.xs)
        .onAppear { if printNow, !opened { opened = true; printing = true } }
        .photosAddOnlyAsk(isPresented: $askingPhotos) { Task { await save() } }
        .alert("pk.saveDenied.title", isPresented: $photosDenied) {
            Button("pk.share") { sharing = [front] }
            Button("pk.openSettings") { if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) } }
            Button("pk.close", role: .cancel) {}
        } message: { Text("pk.saveDenied.body") }
        .sheet(isPresented: Binding(get: { sharing != nil }, set: { if !$0 { sharing = nil } })) {
            ActivitySheet(items: sharing ?? []).presentationDetents([.medium, .large])
        }
        .sheet(isPresented: $texting) { MessageComposer(image: front) { texting = false }.ignoresSafeArea() }
        .sheet(isPresented: $printing) { Group {
            PrintOptionsSheet(image: front, layout: "postcard." + size.rawValue, back: back).themed(theme)
        }.pkSheet(theme) }
    }

    private func save() async {
        switch await SessionController.save([front]) {
        case .saved: BoothAudio.tap(); note = "pk.postcard.saved"
        case .denied: photosDenied = true
        case .lowSpace(let megabytes):
            let key: LocalizedStringKey = "pk.lowSpace \(megabytes)"
            note = key
        case .failed: note = "pk.saveFailed"
        }
    }
}

/// The hagaki postal code typed into its seven boxes (3 + 4 digits), through one hidden number-pad field. It stays on
/// the phone like the rest of the address.
struct PostalCodeBoxes: View {
    @Binding var code: String
    @FocusState private var focused: Bool

    static func digits(_ text: String) -> String { String(text.filter(\.isASCII).filter(\.isNumber).prefix(7)) }

    var body: some View {
        let chars = Array(Self.digits(code))
        VStack(alignment: .leading, spacing: PKSpace.xxs) {
            Text("pk.postcard.postalCode").pkFont(.label)
            ZStack {
                TextField("", text: $code)
                    .keyboardType(.numberPad)
                    .textContentType(.postalCode)
                    .focused($focused)
                    .opacity(0.02)
                    .onChange(of: code) { _, value in
                        let clean = Self.digits(value)
                        if clean != value { code = clean }
                    }
                    .accessibilityLabel(Text("pk.postcard.postalCode"))
                    .accessibilityIdentifier("postcard.postalCode")
                HStack(spacing: PKSpace.xs) {
                    ForEach(0..<7, id: \.self) { k in
                        Text(verbatim: k < chars.count ? String(chars[k]) : "")
                            .pkFont(.numeric)
                            .foregroundStyle(Color(hex: 0xC8283C))
                            .frame(width: 30, height: 40)
                            .overlay(Rectangle().strokeBorder(Color(hex: 0xC8283C), lineWidth: k == chars.count && focused ? 2.5 : 1.2))
                        if k == 2 { Text(verbatim: "-").pkFont(.sectionTitle) }
                    }
                }
                .allowsHitTesting(false)
            }
            .contentShape(Rectangle())
            .onTapGesture { focused = true }
        }
    }
}
