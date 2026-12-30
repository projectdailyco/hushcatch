import SwiftUI
import PhotosUI
import UIKit

// MARK: - Models

struct FishingSpot: Identifiable, Codable, Hashable {
    var id: UUID = UUID()
    var name: String
    var latitude: Double? = nil
    var longitude: Double? = nil
    var notes: String = ""
}

struct CatchRecord: Identifiable, Codable, Hashable {
    var id: UUID = UUID()
    var species: String
    var lengthCm: Double? = nil
    var weightKg: Double? = nil
    var bait: String = ""
    var date: Date = Date()
    var notes: String = ""
    var spotID: UUID? = nil
    var photoFilename: String? = nil
}

private struct StoreData: Codable {
    var spots: [FishingSpot] = []
    var catches: [CatchRecord] = []
}

// MARK: - Store (local files only — nothing is uploaded)

final class FishingStore: ObservableObject {
    @Published var spots: [FishingSpot] = [] { didSet { save() } }
    @Published var catches: [CatchRecord] = [] { didSet { save() } }
    private var loading = false

    private var documentsURL: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    }
    private var dataURL: URL { documentsURL.appendingPathComponent("hushcatch-data.json") }
    private var photosURL: URL { documentsURL.appendingPathComponent("photos", isDirectory: true) }

    init() {
        loading = true
        if let data = try? Data(contentsOf: dataURL),
           let decoded = try? JSONDecoder().decode(StoreData.self, from: data) {
            spots = decoded.spots
            catches = decoded.catches
        }
        loading = false
    }

    private func save() {
        guard !loading else { return }
        let payload = StoreData(spots: spots, catches: catches)
        if let data = try? JSONEncoder().encode(payload) {
            try? data.write(to: dataURL, options: .atomic)
        }
    }

    func spotName(for id: UUID?) -> String {
        guard let id, let spot = spots.first(where: { $0.id == id }) else { return "No spot" }
        return spot.name
    }

    func addSpot(_ spot: FishingSpot) { spots.append(spot) }

    func updateSpot(_ spot: FishingSpot) {
        if let index = spots.firstIndex(where: { $0.id == spot.id }) { spots[index] = spot }
    }

    func deleteSpots(at offsets: IndexSet) {
        let removedIDs = Set(offsets.map { spots[$0].id })
        spots.remove(atOffsets: offsets)
        // Keep the catches, just detach them from the deleted spot.
        catches = catches.map { record in
            var copy = record
            if let spotID = copy.spotID, removedIDs.contains(spotID) { copy.spotID = nil }
            return copy
        }
    }

    func addCatch(_ record: CatchRecord) { catches.append(record) }

    func updateCatch(_ record: CatchRecord) {
        if let index = catches.firstIndex(where: { $0.id == record.id }) { catches[index] = record }
    }

    func deleteCatches(at offsets: IndexSet, from sorted: [CatchRecord]) {
        let removedIDs = Set(offsets.map { sorted[$0].id })
        for record in catches where removedIDs.contains(record.id) {
            if let filename = record.photoFilename {
                try? FileManager.default.removeItem(at: photosURL.appendingPathComponent(filename))
            }
        }
        catches.removeAll { removedIDs.contains($0.id) }
    }

    // Photos are copied into the app's own folder; the original library item is untouched.
    func savePhoto(data: Data) -> String? {
        try? FileManager.default.createDirectory(at: photosURL, withIntermediateDirectories: true)
        let filename = UUID().uuidString + ".jpg"
        do {
            try data.write(to: photosURL.appendingPathComponent(filename), options: .atomic)
            return filename
        } catch {
            return nil
        }
    }

    func photoImage(filename: String?) -> UIImage? {
        guard let filename else { return nil }
        return UIImage(contentsOfFile: photosURL.appendingPathComponent(filename).path)
    }

    // MARK: CSV export

    func makeCSVFile() -> URL? {
        let formatter = ISO8601DateFormatter()
        var lines = ["date,species,length_cm,weight_kg,bait,spot,spot_latitude,spot_longitude,notes"]
        for record in catches.sorted(by: { $0.date < $1.date }) {
            let spot = spots.first(where: { $0.id == record.spotID })
            let fields: [String] = [
                formatter.string(from: record.date),
                record.species,
                record.lengthCm.map { String($0) } ?? "",
                record.weightKg.map { String($0) } ?? "",
                record.bait,
                spot?.name ?? "",
                spot?.latitude.map { String($0) } ?? "",
                spot?.longitude.map { String($0) } ?? "",
                record.notes
            ]
            lines.append(fields.map(csvEscape).joined(separator: ","))
        }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("hushcatch-export.csv")
        do {
            try lines.joined(separator: "\n").write(to: url, atomically: true, encoding: .utf8)
            return url
        } catch {
            return nil
        }
    }

    private func csvEscape(_ value: String) -> String {
        if value.contains(",") || value.contains("\"") || value.contains("\n") {
            return "\"" + value.replacingOccurrences(of: "\"", with: "\"\"") + "\""
        }
        return value
    }
}

// MARK: - Root

struct ContentView: View {
    var body: some View {
        TabView {
            CatchLogView()
                .tabItem { Label("Log", systemImage: "fish") }
            SpotsView()
                .tabItem { Label("Private Spots", systemImage: "lock.fill") }
            StatsView()
                .tabItem { Label("Stats", systemImage: "chart.bar") }
            SettingsView()
                .tabItem { Label("Settings", systemImage: "gearshape") }
        }
    }
}

private func formatDate(_ date: Date) -> String {
    let formatter = DateFormatter()
    formatter.dateStyle = .medium
    formatter.timeStyle = .short
    return formatter.string(from: date)
}

// MARK: - Catch log

struct CatchLogView: View {
    @EnvironmentObject var store: FishingStore
    @State private var showingAdd = false
    @State private var editing: CatchRecord? = nil

    private var sorted: [CatchRecord] { store.catches.sorted(by: { $0.date > $1.date }) }

    var body: some View {
        NavigationStack {
            Group {
                if sorted.isEmpty {
                    ContentUnavailableView(
                        "No catches yet",
                        systemImage: "fish",
                        description: Text("Log your first catch. Everything stays on this device — no account, no feed, no public spots.")
                    )
                } else {
                    List {
                        ForEach(sorted) { record in
                            Button { editing = record } label: {
                                CatchRow(record: record)
                            }
                            .buttonStyle(.plain)
                        }
                        .onDelete { offsets in store.deleteCatches(at: offsets, from: sorted) }
                    }
                }
            }
            .navigationTitle("HushCatch")
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button { showingAdd = true } label: { Image(systemName: "plus") }
                }
            }
            .sheet(isPresented: $showingAdd) { CatchFormView(existing: nil) }
            .sheet(item: $editing) { record in CatchFormView(existing: record) }
        }
    }
}

struct CatchRow: View {
    @EnvironmentObject var store: FishingStore
    let record: CatchRecord

    var body: some View {
        HStack(spacing: 12) {
            if let image = store.photoImage(filename: record.photoFilename) {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
                    .frame(width: 52, height: 52)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
            } else {
                Image(systemName: "fish")
                    .frame(width: 52, height: 52)
                    .background(Color.secondary.opacity(0.12))
                    .clipShape(RoundedRectangle(cornerRadius: 8))
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(record.species.isEmpty ? "Unknown species" : record.species)
                    .font(.headline)
                Text(detailLine)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                Text("\(store.spotName(for: record.spotID)) · \(formatDate(record.date))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 2)
    }

    private var detailLine: String {
        var parts: [String] = []
        if let length = record.lengthCm { parts.append(String(format: "%.1f cm", length)) }
        if let weight = record.weightKg { parts.append(String(format: "%.2f kg", weight)) }
        if !record.bait.isEmpty { parts.append(record.bait) }
        return parts.isEmpty ? "No measurements" : parts.joined(separator: " · ")
    }
}

struct CatchFormView: View {
    @EnvironmentObject var store: FishingStore
    @Environment(\.dismiss) var dismiss
    let existing: CatchRecord?

    @State private var species = ""
    @State private var lengthText = ""
    @State private var weightText = ""
    @State private var bait = ""
    @State private var date = Date()
    @State private var notes = ""
    @State private var spotID: UUID? = nil
    @State private var photoItem: PhotosPickerItem? = nil
    @State private var newPhotoData: Data? = nil
    @State private var existingPhotoFilename: String? = nil
    @State private var populated = false

    var body: some View {
        NavigationStack {
            Form {
                Section("Catch") {
                    TextField("Species", text: $species)
                    TextField("Length (cm)", text: $lengthText)
                        .keyboardType(.decimalPad)
                    TextField("Weight (kg)", text: $weightText)
                        .keyboardType(.decimalPad)
                    TextField("Bait / lure", text: $bait)
                    DatePicker("Date", selection: $date)
                }
                Section("Private spot") {
                    Picker("Spot", selection: $spotID) {
                        Text("No spot").tag(UUID?.none)
                        ForEach(store.spots) { spot in
                            Text(spot.name).tag(UUID?.some(spot.id))
                        }
                    }
                    Text("Spots are stored only on this device and are never shared.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Section("Photo") {
                    if let data = newPhotoData, let image = UIImage(data: data) {
                        Image(uiImage: image)
                            .resizable()
                            .scaledToFit()
                            .frame(maxHeight: 200)
                    } else if let image = store.photoImage(filename: existingPhotoFilename) {
                        Image(uiImage: image)
                            .resizable()
                            .scaledToFit()
                            .frame(maxHeight: 200)
                    }
                    PhotosPicker(selection: $photoItem, matching: .images) {
                        Label("Choose photo", systemImage: "photo")
                    }
                }
                Section("Notes") {
                    TextField("Weather, water, what worked…", text: $notes, axis: .vertical)
                        .lineLimit(3...6)
                }
            }
            .navigationTitle(existing == nil ? "Log Catch" : "Edit Catch")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }
                        .disabled(species.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            .onAppear { populate() }
            .onChange(of: photoItem) { _, newItem in
                Task {
                    if let data = try? await newItem?.loadTransferable(type: Data.self) {
                        newPhotoData = data
                    }
                }
            }
        }
    }

    private func populate() {
        guard !populated, let record = existing else { populated = true; return }
        populated = true
        species = record.species
        lengthText = record.lengthCm.map { String($0) } ?? ""
        weightText = record.weightKg.map { String($0) } ?? ""
        bait = record.bait
        date = record.date
        notes = record.notes
        spotID = record.spotID
        existingPhotoFilename = record.photoFilename
    }

    private func save() {
        var record = existing ?? CatchRecord(species: "")
        record.species = species.trimmingCharacters(in: .whitespaces)
        record.lengthCm = Double(lengthText.replacingOccurrences(of: ",", with: "."))
        record.weightKg = Double(weightText.replacingOccurrences(of: ",", with: "."))
        record.bait = bait.trimmingCharacters(in: .whitespaces)
        record.date = date
        record.notes = notes
        record.spotID = spotID
        if let data = newPhotoData, let filename = store.savePhoto(data: data) {
            record.photoFilename = filename
        }
        if existing == nil {
            store.addCatch(record)
        } else {
            store.updateCatch(record)
        }
        dismiss()
    }
}

// MARK: - Private spots

struct SpotsView: View {
    @EnvironmentObject var store: FishingStore
    @State private var showingAdd = false
    @State private var editing: FishingSpot? = nil

    var body: some View {
        NavigationStack {
            Group {
                if store.spots.isEmpty {
                    ContentUnavailableView(
                        "No private spots",
                        systemImage: "lock.fill",
                        description: Text("Add a spot with a name only, or type coordinates yourself. There is no map, no upload and no social feed — your spots never leave this phone.")
                    )
                } else {
                    List {
                        ForEach(store.spots) { spot in
                            Button { editing = spot } label: {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(spot.name).font(.headline)
                                    Text(spotDetail(spot))
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                            .buttonStyle(.plain)
                        }
                        .onDelete { offsets in store.deleteSpots(at: offsets) }
                    }
                }
            }
            .navigationTitle("Private Spots")
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button { showingAdd = true } label: { Image(systemName: "plus") }
                }
            }
            .sheet(isPresented: $showingAdd) { SpotFormView(existing: nil) }
            .sheet(item: $editing) { spot in SpotFormView(existing: spot) }
        }
    }

    private func spotDetail(_ spot: FishingSpot) -> String {
        let count = store.catches.filter { $0.spotID == spot.id }.count
        var parts = ["\(count) catch\(count == 1 ? "" : "es")"]
        if let lat = spot.latitude, let lon = spot.longitude {
            parts.append(String(format: "%.5f, %.5f", lat, lon))
        }
        if !spot.notes.isEmpty { parts.append(spot.notes) }
        return parts.joined(separator: " · ")
    }
}

struct SpotFormView: View {
    @EnvironmentObject var store: FishingStore
    @Environment(\.dismiss) var dismiss
    let existing: FishingSpot?

    @State private var name = ""
    @State private var latitudeText = ""
    @State private var longitudeText = ""
    @State private var notes = ""
    @State private var populated = false

    var body: some View {
        NavigationStack {
            Form {
                Section("Spot") {
                    TextField("Name (only you see this)", text: $name)
                    TextField("Notes — access, structure, best tide…", text: $notes, axis: .vertical)
                        .lineLimit(2...5)
                }
                Section("Coordinates (optional, typed by you)") {
                    TextField("Latitude", text: $latitudeText)
                        .keyboardType(.numbersAndPunctuation)
                    TextField("Longitude", text: $longitudeText)
                        .keyboardType(.numbersAndPunctuation)
                    Text("HushCatch does not read your location and has no map data. Coordinates are stored only in this app's local file.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle(existing == nil ? "Add Spot" : "Edit Spot")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }
                        .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            .onAppear {
                guard !populated else { return }
                populated = true
                if let spot = existing {
                    name = spot.name
                    latitudeText = spot.latitude.map { String($0) } ?? ""
                    longitudeText = spot.longitude.map { String($0) } ?? ""
                    notes = spot.notes
                }
            }
        }
    }

    private func save() {
        var spot = existing ?? FishingSpot(name: "")
        spot.name = name.trimmingCharacters(in: .whitespaces)
        spot.latitude = Double(latitudeText.replacingOccurrences(of: ",", with: "."))
        spot.longitude = Double(longitudeText.replacingOccurrences(of: ",", with: "."))
        spot.notes = notes
        if existing == nil {
            store.addSpot(spot)
        } else {
            store.updateSpot(spot)
        }
        dismiss()
    }
}

// MARK: - Stats

struct StatsView: View {
    @EnvironmentObject var store: FishingStore

    var body: some View {
        NavigationStack {
            Group {
                if store.catches.isEmpty {
                    ContentUnavailableView(
                        "No stats yet",
                        systemImage: "chart.bar",
                        description: Text("Personal bests and spot / bait / season breakdowns appear after you log catches.")
                    )
                } else {
                    List {
                        Section("Overview") {
                            LabeledContent("Total catches", value: "\(store.catches.count)")
                            LabeledContent("Species", value: "\(Set(store.catches.map { $0.species }).count)")
                            LabeledContent("Private spots", value: "\(store.spots.count)")
                        }
                        Section("Personal best per species (longest)") {
                            ForEach(personalBests, id: \.species) { best in
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(best.species).font(.headline)
                                    Text(best.detail)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                        Section("By spot") {
                            ForEach(countsBySpot, id: \.name) { row in
                                LabeledContent(row.name, value: "\(row.count)")
                            }
                        }
                        Section("By bait / lure") {
                            ForEach(countsByBait, id: \.name) { row in
                                LabeledContent(row.name, value: "\(row.count)")
                            }
                        }
                        Section("By season") {
                            ForEach(countsBySeason, id: \.name) { row in
                                LabeledContent(row.name, value: "\(row.count)")
                            }
                        }
                    }
                }
            }
            .navigationTitle("Stats")
        }
    }

    private struct BestRow { let species: String; let detail: String }
    private struct CountRow { let name: String; let count: Int }

    private var personalBests: [BestRow] {
        let grouped = Dictionary(grouping: store.catches, by: { $0.species })
        return grouped.keys.sorted().map { species in
            let records = grouped[species] ?? []
            let longest = records.max(by: { ($0.lengthCm ?? 0) < ($1.lengthCm ?? 0) })
            let heaviest = records.max(by: { ($0.weightKg ?? 0) < ($1.weightKg ?? 0) })
            var parts: [String] = ["\(records.count) caught"]
            if let length = longest?.lengthCm {
                parts.append(String(format: "longest %.1f cm", length))
            }
            if let weight = heaviest?.weightKg {
                parts.append(String(format: "heaviest %.2f kg", weight))
            }
            if let date = longest?.date {
                parts.append(formatDate(date))
            }
            return BestRow(species: species, detail: parts.joined(separator: " · "))
        }
    }

    private func counts(_ key: (CatchRecord) -> String) -> [CountRow] {
        let grouped = Dictionary(grouping: store.catches, by: key)
        return grouped
            .map { CountRow(name: $0.key, count: $0.value.count) }
            .sorted(by: { $0.count > $1.count })
    }

    private var countsBySpot: [CountRow] {
        counts { store.spotName(for: $0.spotID) }
    }

    private var countsByBait: [CountRow] {
        counts { $0.bait.isEmpty ? "Not recorded" : $0.bait }
    }

    private var countsBySeason: [CountRow] {
        let order = ["Spring", "Summer", "Autumn", "Winter"]
        let rows = counts { seasonName(for: $0.date) }
        return order.compactMap { name in rows.first(where: { $0.name == name }) }
    }

    private func seasonName(for date: Date) -> String {
        switch Calendar.current.component(.month, from: date) {
        case 3...5: return "Spring"
        case 6...8: return "Summer"
        case 9...11: return "Autumn"
        default: return "Winter"
        }
    }
}

// MARK: - Settings / export / paywall placeholder

struct SettingsView: View {
    @EnvironmentObject var store: FishingStore
    @State private var showingPaywall = false
    @State private var exportURL: URL? = nil

    var body: some View {
        NavigationStack {
            Form {
                Section("Your data") {
                    Text("No account. No ads. No social feed. Spots and catches are stored only in this app's local file on this device.")
                        .font(.subheadline)
                    if let exportURL {
                        ShareLink(item: exportURL) {
                            Label("Share CSV export", systemImage: "square.and.arrow.up")
                        }
                    } else {
                        Button {
                            exportURL = store.makeCSVFile()
                        } label: {
                            Label("Prepare CSV export", systemImage: "tablecells")
                        }
                        .disabled(store.catches.isEmpty)
                    }
                    Text("CSV includes spot names and any coordinates you typed — share it only with people you trust.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Section("HushCatch Pro") {
                    Button {
                        showingPaywall = true
                    } label: {
                        Label("US$14.99 one-time — no subscription", systemImage: "lock.open")
                    }
                }
                Section("About this prototype") {
                    Text("Core prototype: local catch log, private spots, personal bests, stats and CSV export. No maps or fish data, no real purchase yet.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Settings")
            .sheet(isPresented: $showingPaywall) { PaywallView() }
        }
    }
}

struct PaywallView: View {
    @Environment(\.dismiss) var dismiss

    var body: some View {
        NavigationStack {
            VStack(spacing: 16) {
                Image(systemName: "lock.fill")
                    .font(.largeTitle)
                Text("Your spots stay yours.")
                    .font(.title2.bold())
                Text("Planned pricing: US$14.99 once. No subscription, no account, no ads, and your private spots are never uploaded or published.")
                    .multilineTextAlignment(.center)
                    .foregroundStyle(.secondary)
                Text("Prototype placeholder — purchases are not enabled in this build.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Button("Not now") { dismiss() }
                    .buttonStyle(.borderedProminent)
            }
            .padding()
            .navigationTitle("HushCatch Pro")
        }
    }
}
