import PhotosUI
import SwiftUI
import UIKit

/// Sends a photo of a hand-drawn plan to the server that reads it. The key for
/// the AI service lives on that server, never in the app.
enum SketchService {
    static let endpoint = URL(string: "https://web-production-4d59e.up.railway.app/room-sketch")!

    struct Failure: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    /// The photo with its longest side cut to 2000 px, as a JPEG data URL.
    static func dataURL(_ image: UIImage) -> String? {
        let longest = max(image.size.width, image.size.height)
        guard longest > 0 else { return nil }
        let scale = longest > 2000 ? 2000 / longest : 1
        let size = CGSize(width: (image.size.width * scale).rounded(), height: (image.size.height * scale).rounded())
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let small = UIGraphicsImageRenderer(size: size, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: size))
        }
        guard let jpeg = small.jpegData(compressionQuality: 0.8) else { return nil }
        return "data:image/jpeg;base64," + jpeg.base64EncodedString()
    }

    static func read(image: UIImage, description: String) async throws -> SketchReading {
        guard let photo = dataURL(image) else { throw Failure(message: "The photo could not be prepared.") }
        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.timeoutInterval = 180
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: ["image": photo, "description": description])
        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if status == 200, let reading = try? JSONDecoder().decode(SketchReading.self, from: data) {
            return reading
        }
        let object = try? JSONSerialization.jsonObject(with: data)
        let said = (object as? [String: Any])?["error"] as? String
        throw Failure(message: said ?? "The server could not read the drawing (\(status)).")
    }
}

/// The system camera, for one photo.
struct SketchCamera: UIViewControllerRepresentable {
    let done: (UIImage?) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(done: done) }

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = .camera
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ controller: UIImagePickerController, context: Context) {}

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let done: (UIImage?) -> Void
        init(done: @escaping (UIImage?) -> Void) { self.done = done }

        func imagePickerController(_ picker: UIImagePickerController,
                                   didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            done(info[.originalImage] as? UIImage)
        }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) { done(nil) }
    }
}

/// Photo of a drawing plus a description, read into a room. The reading is
/// shown number by number before anything is created: the person confirms
/// or corrects what was read.
struct SketchImportScreen: View {
    /// A room already measured (scanned or typed). When set, the drawing's
    /// fixtures are laid onto it and its walls are kept.
    var onto: KitchenPlan? = nil
    /// Called with the finished plan, or nil when cancelled.
    let done: (KitchenPlan?) -> Void

    @State private var drawn: KitchenPlan?
    @State private var turn = 0

    @State private var image: UIImage?
    @State private var picked: PhotosPickerItem?
    @State private var showCamera = false
    @State private var words = ""
    @State private var reading: SketchReading?
    @State private var busy = false
    @State private var problem: String?

    var body: some View {
        NavigationStack {
            Form {
                if let drawn, let onto {
                    LaidOntoRoom(room: onto, drawing: drawn, turn: $turn)
                } else if reading != nil {
                    SketchReview(reading: Binding(get: { reading ?? .empty }, set: { reading = $0 }))
                } else {
                    capture
                }
            }
            .navigationTitle(drawn != nil ? "On the measured room" : reading == nil ? "Photo of a drawing" : "Check what was read")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { done(nil) }
                }
                if let drawn, let onto {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Add to room") { done(LaidOntoRoom.result(room: onto, drawing: drawn, turn: turn)) }
                    }
                } else if let reading, onto != nil {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Lay onto room") {
                            turn = 0
                            drawn = KitchenPlan.fromSketch(reading, name: "")
                        }
                        .disabled(KitchenPlan.fromSketch(reading, name: "") == nil)
                    }
                } else if let reading {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Create room") {
                            let type = KRoomType(rawValue: reading.roomType) ?? .kitchen
                            done(KitchenPlan.fromSketch(reading, name: type.label))
                        }
                        .disabled(KitchenPlan.fromSketch(reading, name: "") == nil)
                    }
                }
            }
        }
        .fullScreenCover(isPresented: $showCamera) {
            SketchCamera { shot in
                showCamera = false
                if let shot { image = shot }
            }
            .ignoresSafeArea()
        }
        .onChange(of: picked) { _, item in
            guard let item else { return }
            Task { @MainActor in
                if let data = try? await item.loadTransferable(type: Data.self), let opened = UIImage(data: data) {
                    image = opened
                    problem = nil
                } else {
                    problem = "That photo could not be opened."
                }
            }
        }
    }

    @ViewBuilder private var capture: some View {
        Section {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
                    .frame(maxHeight: 260)
                    .frame(maxWidth: .infinity)
            }
            Button {
                showCamera = true
            } label: {
                Label(image == nil ? "Take a photo" : "Take it again", systemImage: "camera")
            }
            .disabled(!UIImagePickerController.isSourceTypeAvailable(.camera))
            PhotosPicker(selection: $picked, matching: .images) {
                Label("Choose from photos", systemImage: "photo")
            }
        } header: {
            Text("The drawing")
        } footer: {
            Text(onto == nil
                 ? "Draw the room from above. Write each wall's length beside it, mark doors and windows, and write how far they are from a corner if you know. Photograph it straight on, in good light."
                 : "Draw this room from above with what you want in it, and mark its doors and windows so the drawing can be lined up with the measured room. The room keeps its measured walls; the drawing only says what goes where.")
        }
        Section {
            TextEditor(text: $words)
                .frame(minHeight: 110)
        } header: {
            Text("What goes where")
        } footer: {
            Text("In Spanish or English, as you would tell a builder: \"regadera en la esquina del fondo, taza junto a la ventana, lavabo de 80 cm a la derecha de la puerta\".")
        }
        Section {
            Button {
                read()
            } label: {
                if busy {
                    HStack(spacing: 10) {
                        ProgressView()
                        Text("Reading the drawing. This can take a minute.")
                    }
                } else {
                    Label("Read the drawing", systemImage: "text.viewfinder")
                }
            }
            .disabled(image == nil || busy)
            if let problem {
                Text(problem).foregroundStyle(.red)
            }
        } footer: {
            Text("The photo and your description are sent to the EmpowerTours server and to Anthropic's Claude to be read. You check every number before a room is created.")
        }
    }

    private func read() {
        guard let image else { return }
        busy = true
        problem = nil
        let said = onto.map { words + "\n\n" + $0.measuredHint } ?? words
        Task { @MainActor in
            do {
                reading = try await SketchService.read(image: image, description: said)
            } catch {
                problem = error.localizedDescription
            }
            busy = false
        }
    }
}

/// A drawing's fixtures shown on a measured room, with a button to turn the
/// drawing when it was lined up the wrong way round.
struct LaidOntoRoom: View {
    let room: KitchenPlan
    let drawing: KitchenPlan
    /// How many times "turn" was tapped: steps through the four ways, best fit first.
    @Binding var turn: Int

    static func result(room: KitchenPlan, drawing: KitchenPlan, turn: Int) -> KitchenPlan {
        let order = room.turnsByFit(for: drawing)
        return room.taking(itemsOf: drawing, turns: order[((turn % 4) + 4) % 4])
    }

    var body: some View {
        let merged = LaidOntoRoom.result(room: room, drawing: drawing, turn: turn)
        let errors = merged.issues().filter { $0.level == .error }.count
        Section {
            KitchenPlanCanvas(plan: merged, selected: nil, flagged: [], dark: true, zoom: 1, pan: .zero)
                .frame(height: 280)
                .allowsHitTesting(false)
            Button {
                turn += 1
            } label: {
                Label("Turn the drawing a quarter turn", systemImage: "rotate.right")
            }
        } header: {
            Text("\(drawing.items.count) from the drawing, on the measured walls")
        } footer: {
            Text("The walls, doors and windows are the measured room's. Each thing from the drawing keeps its size and goes to the measured wall that matches the one it was drawn on, or to the nearest if the scan has no such wall, at the same share of the way along. The drawing was lined up by its walls and its doors and windows: if it is the wrong way round, turn it."
                 + (room.items.isEmpty ? "" : " What was already in the room is kept: delete what the new design replaces.")
                 + (errors > 0 ? " \(errors) thing\(errors == 1 ? "" : "s") overlap or do not fit: move them on the plan afterwards." : ""))
        }
    }
}

/// A new scan of a room that so far only existed as a drawing: the drawing's
/// fixtures on the scan's walls.
struct ScanOntoDrawingSheet: View {
    let scan: KitchenPlan
    let drawing: KitchenPlan
    let done: (KitchenPlan?) -> Void
    @State private var turn = 0

    var body: some View {
        NavigationStack {
            Form {
                LaidOntoRoom(room: scan, drawing: drawing, turn: $turn)
            }
            .navigationTitle("On the scanned room")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { done(nil) } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save as new room") { done(LaidOntoRoom.result(room: scan, drawing: drawing, turn: turn)) }
                }
            }
        }
    }
}

/// The reading, one number per row. A row that was estimated says so; editing
/// it marks it as given by the person.
private struct SketchReview: View {
    @Binding var reading: SketchReading

    var body: some View {
        if let plan = KitchenPlan.fromSketch(reading, name: "") {
            Section {
                KitchenPlanCanvas(plan: plan, selected: nil, flagged: [], dark: true, zoom: 1, pan: .zero)
                    .frame(height: 240)
                    .allowsHitTesting(false)
                if reading.closes && reading.closureGap >= 10 {
                    Text("Followed in order, these walls end \(cmText(reading.closureGap)) cm from where they began. One length is probably misread: compare them with the drawing. The last wall has been stretched to close the room.")
                        .font(.footnote)
                        .foregroundStyle(.orange)
                } else if !reading.closes && reading.walls.count >= 4 {
                    Text("These walls do not meet up into a room, so they are kept as an open run. Check the lengths and directions.")
                        .font(.footnote)
                        .foregroundStyle(.orange)
                }
            }
        } else {
            Section {
                Text("A wall is missing its length or direction. Fill it in below.")
                    .foregroundStyle(.orange)
            }
        }
        if let whole = KitchenPlan.fromSketch(asOnePiece, name: "").flatMap(corner) {
            Section {
                Toggle("One cabinet round the corner", isOn: Binding(
                    get: { reading.cornersApart != true },
                    set: { reading.cornersApart = $0 ? nil : true }))
            } footer: {
                Text("\(whole) The drawing gives no depth, height or curve radius: the workshop sheet marks them to be measured until you type them on the plan.")
            }
        }
        if !reading.questions.isEmpty {
            Section("Could not be read for sure") {
                ForEach(Array(reading.questions.enumerated()), id: \.offset) { _, q in
                    Text(q).font(.footnote)
                }
            }
        }
        Section {
            Picker("Room", selection: $reading.roomType) {
                ForEach(KRoomType.allCases) { type in
                    Text(type.label).tag(type.rawValue)
                }
            }
        }
        Section {
            ForEach(Array(reading.walls.indices), id: \.self) { i in
                NumberField(label: wallLabel(i), value: Binding(
                    get: { reading.walls.indices.contains(i) ? reading.walls[i].length : 0 },
                    set: { v in
                        guard reading.walls.indices.contains(i) else { return }
                        reading.walls[i].length = v
                        reading.walls[i].measured = true
                    }))
            }
        } header: {
            Text("Walls, clockwise from the top of the drawing")
        } footer: {
            Text("\"Estimated\" means no number was found for that wall, so its length was guessed from the drawing's proportions. Type the real one.")
        }
        if !reading.openings.isEmpty {
            Section {
                ForEach(Array(reading.openings.indices), id: \.self) { i in
                    let o = reading.openings[i]
                    VStack(alignment: .leading, spacing: 4) {
                        Text("\(o.kind.capitalized) in wall \(o.wall + 1)\(o.measured ? "" : " · estimated")")
                            .font(.subheadline.weight(.semibold))
                        NumberField(label: "From the wall's start", value: Binding(
                            get: { reading.openings.indices.contains(i) ? reading.openings[i].offset : 0 },
                            set: { v in
                                guard reading.openings.indices.contains(i) else { return }
                                reading.openings[i].offset = v
                                reading.openings[i].measured = true
                            }))
                        NumberField(label: "Width", value: Binding(
                            get: { reading.openings.indices.contains(i) ? reading.openings[i].width : 0 },
                            set: { v in
                                guard reading.openings.indices.contains(i) else { return }
                                reading.openings[i].width = v
                            }))
                    }
                }
                .onDelete { reading.openings.remove(atOffsets: $0) }
            } header: {
                Text("Doors and windows")
            } footer: {
                Text("A wall starts at the corner you reach first going clockwise round the drawing: the left end of the top wall, the top end of the right-hand wall. A width of 0 uses the usual size.")
            }
        }
        if !reading.items.isEmpty {
            Section {
                ForEach(Array(reading.items.indices), id: \.self) { i in
                    let it = reading.items[i]
                    VStack(alignment: .leading, spacing: 4) {
                        Text(itemTitle(it))
                            .font(.subheadline.weight(.semibold))
                        if it.wall >= 0 {
                            NumberField(label: "From the wall's start", value: Binding(
                                get: { reading.items.indices.contains(i) ? reading.items[i].offset : 0 },
                                set: { v in
                                    guard reading.items.indices.contains(i) else { return }
                                    reading.items[i].offset = v
                                    reading.items[i].measured = true
                                }))
                        }
                        NumberField(label: "Width", value: Binding(
                            get: { reading.items.indices.contains(i) ? reading.items[i].width : 0 },
                            set: { v in
                                guard reading.items.indices.contains(i) else { return }
                                reading.items[i].width = v
                            }))
                    }
                }
                .onDelete { reading.items.remove(atOffsets: $0) }
            } header: {
                Text("What goes in the room")
            } footer: {
                Text("Swipe a row away to leave it out. Positions marked estimated came from the drawing or your description without a number: you can drag each item on the plan afterwards, or swap it for a real model from the catalogue.")
            }
        }
    }

    private var asOnePiece: SketchReading {
        var one = reading
        one.cornersApart = nil
        return one
    }

    /// What was made one piece, or nil when no two cabinets share a corner.
    private func corner(_ plan: KitchenPlan) -> String? {
        for it in plan.items {
            guard let corner = it.corner, let w = it.wall, let side = plan.cornerSide(it) else { continue }
            return "Two cabinets meet in the corner and take up the same place there, so they are one piece: "
                + "\(cmText(it.width)) along wall \(w + 1) and \(cmText(corner.length)) along wall \(side.wall + 1), from the corner."
        }
        return nil
    }

    private func wallLabel(_ i: Int) -> String {
        let w = reading.walls[i]
        let way: String
        switch w.direction {
        case "right": way = "going right"
        case "down": way = "going down"
        case "left": way = "going left"
        case "up": way = "going up"
        default: way = w.direction
        }
        return "Wall \(i + 1) (\(way))\(w.measured ? "" : " · estimated")"
    }

    private func itemTitle(_ it: SketchItem) -> String {
        let kind = (KItemKind(rawValue: it.kind) ?? .other).label
        let name = it.label.isEmpty ? kind : "\(it.label) (\(kind))"
        let place = it.wall >= 0 ? "wall \(it.wall + 1)" : "standing free"
        return "\(name), \(place)\(it.measured ? "" : " · estimated")"
    }
}
