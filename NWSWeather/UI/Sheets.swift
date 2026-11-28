import SwiftUI
import MapKit

struct LocationsSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var query = UserDefaults.standard.string(forKey: "searchQuery") ?? ""
    @State private var found: [Place] = []
    @State private var searching = false
    var body: some View {
        NavigationStack {
            List {
                if query.trimmingCharacters(in: .whitespaces).isEmpty {
                    Section {
                        Button { Task { await model.useMyLocation(); dismiss() } } label: { Label("Use My Location", systemImage: "location.fill") }
                            .accessibilityIdentifier("btn.myLocation")
                    }
                    Section("Saved Locations") {
                        ForEach(model.places) { p in
                            Button { model.select(p); dismiss() } label: { row(p) }
                                .listRowBackground(p.id == model.selectedID ? Color.white.opacity(0.14) : nil)
                                .accessibilityIdentifier("loc.\(p.name)")
                        }
                        .onDelete { idx in for i in idx { model.remove(model.places[i]) } }
                        .onMove { from, to in model.places.move(fromOffsets: from, toOffset: to) }
                    }
                    if let ref = model.referencePoint {
                        Section("Nearby Places") {
                            ForEach(nearby(ref)) { p in
                                Button { model.add(p); dismiss() } label: { placeRow(p) }
                                    .accessibilityIdentifier("nearby.\(p.name).\(p.state)")
                            }
                        }
                    }
                } else {
                    let local = Cities.search(query, near: model.referencePoint)
                    let results = local + found.filter { f in !local.contains { $0.name == f.name && $0.state == f.state } }
                    Section(results.isEmpty ? (searching ? "Searching…" : "No matches") : "Results") {
                        ForEach(results) { p in
                            Button { model.add(p); dismiss() } label: { placeRow(p) }
                                .accessibilityIdentifier("result.\(p.name).\(p.state)")
                        }
                        if results.isEmpty { if !searching { Text("Search U.S. cities and towns, or enter coordinates like “61.2, -149.9”.").font(.footnote).foregroundStyle(.secondary) } }
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .navigationTitle("Locations").navigationBarTitleDisplayMode(.inline)
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search city or lat, lon")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { EditButton().accessibilityIdentifier("btn.edit") }
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() }.accessibilityIdentifier("btn.done") }
            }
            .task { for p in model.places { await model.loadQuick(p) } }
            .task(id: query) { await lookup() }
        }
        .accessibilityIdentifier("sheet.locations")
    }
    /// Name → coordinates only (MapKit geocoding, US results). All weather data still comes from the NWS.
    private func lookup() async {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard q.count >= 2 else { found = []; return }
        searching = true; defer { searching = false }
        try? await Task.sleep(for: .milliseconds(350))
        if Task.isCancelled { return }
        // Cities outside the NWS's coverage (worldwide name search).
        let world = await OpenMeteo.searchCities(q)
        if Task.isCancelled { return }
        found = world
        guard q.count >= 3, Cities.search(q).count < 5 else { return }
        let req = MKLocalSearch.Request(); req.naturalLanguageQuery = q; req.resultTypes = [.address, .pointOfInterest]
        guard let resp = try? await MKLocalSearch(request: req).start() else { return }
        var out: [Place] = []
        for m in resp.mapItems {
            let pm = m.placemark
            guard pm.isoCountryCode == "US", let name = pm.locality ?? m.name, let st = pm.administrativeArea else { continue }
            if !out.contains(where: { $0.name == name && $0.state == st }) { out.append(Place(name: name, state: st, lat: pm.coordinate.latitude, lon: pm.coordinate.longitude)) }
        }
        found = world + out
    }

    private func nearby(_ ref: (lat: Double, lon: Double)) -> [Place] {
        Cities.nearest(to: ref, count: 40).filter { c in !model.places.contains { abs($0.lat - c.lat) < 0.02 && abs($0.lon - c.lon) < 0.02 } }.prefix(20).map { $0 }
    }

    private func placeRow(_ p: Place) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 1) {
                Text(p.name)
                if let ref = model.referencePoint, !p.state.isEmpty {
                    let mi = Cities.miles(ref.lat, ref.lon, p.lat, p.lon)
                    Text(model.units.system == .imperial ? "\(Int(mi.rounded())) mi away" : "\(Int((mi * 1.609344).rounded())) km away").font(.caption).foregroundStyle(.secondary)
                }
            }
            Spacer()
            Text(p.state).foregroundStyle(.secondary)
        }
    }

    private func row(_ p: Place) -> some View {
        let snap = model.snapshots[p.id], q = model.quick[p.id]
        let wx = snap?.current.wx ?? q?.wx
        return HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 5) {
                    if p.isCurrentLocation { Image(systemName: "location.fill").font(.caption) }
                    Text(p.name).font(.system(size: 18, weight: .semibold))
                    if let n = snap?.alerts.count, n > 0 { Label("\(n)", systemImage: "exclamationmark.triangle.fill").labelStyle(.titleAndIcon).font(.system(size: 11, weight: .bold)).foregroundStyle(.yellow) }
                }
                Text(snap.map { $0.current.text.isEmpty ? ($0.hourly.first?.short ?? "") : $0.current.text } ?? q?.wx.label ?? p.state).font(.system(size: 13)).foregroundStyle(.secondary).lineLimit(1)
                if let d = snap?.days.first { Text("H:\(model.units.tStr(d.hi))  L:\(model.units.tStr(d.lo))  ·  \(p.state)").font(.system(size: 12)).foregroundStyle(.secondary) }
            }
            Spacer()
            if let wx, let t = snap?.current.tempF ?? q?.tempF {
                WXIcon(wx: wx, isDay: q?.isDay ?? true, size: 22)
                Text(model.units.tStr(t)).font(.system(size: 30, weight: .light)).monospacedDigit()
            } else { ProgressView() }
        }.foregroundStyle(.primary)
    }
}

struct SettingsSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        @Bindable var m = model
        NavigationStack {
            Form {
                Section("Units") {
                    Picker("Temperature", selection: $m.units.temp) { ForEach(TempUnit.allCases) { Text($0.rawValue).tag($0) } }.pickerStyle(.segmented).accessibilityIdentifier("set.temp")
                    Picker("Wind, pressure, distance", selection: $m.units.system) { ForEach(UnitSystem.allCases) { Text($0.rawValue).tag($0) } }.pickerStyle(.segmented).accessibilityIdentifier("set.system")
                }
                Section {
                    Picker("Weather effects", selection: $m.effects) { ForEach(EffectsMode.allCases) { Text($0.rawValue).tag($0) } }.pickerStyle(.segmented).accessibilityIdentifier("set.effects")
                } header: { Text("Effects") } footer: { Text("Snow piles up on the cards and rain drips off them. Reduced uses fewer particles; Off disables all animation.") }
                Section {
                    Button { model.sim = nil } label: { HStack { Label("Live NWS conditions", systemImage: "dot.radiowaves.left.and.right"); Spacer(); if model.sim == nil { Image(systemName: "checkmark") } } }
                        .accessibilityIdentifier("sim.live")
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 104), spacing: 8)], spacing: 8) {
                        ForEach(SimScenario.allCases) { s in
                            Button { model.sim = s; model.fx.resetSurfaces() } label: {
                                VStack(spacing: 4) { WXIcon(wx: WX.scenario(s), isDay: model.simTime != .night, size: 22); Text(s.title).font(.system(size: 12, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.8) }
                                    .frame(maxWidth: .infinity).padding(.vertical, 8)
                                    .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(model.sim == s ? Color.white.opacity(0.28) : Color.white.opacity(0.1)))
                            }.buttonStyle(.plain).accessibilityIdentifier("sim.\(s.rawValue)")
                        }
                    }.listRowInsets(EdgeInsets(top: 8, leading: 12, bottom: 8, trailing: 12)).listRowBackground(Color.clear)
                    Picker("Time of day", selection: $m.simTime) { ForEach(SimTime.allCases) { Text($0.rawValue).tag($0) } }.pickerStyle(.segmented).accessibilityIdentifier("sim.time")
                    Picker("Accumulation speed", selection: $m.timelapse) { Text("1×").tag(1.0); Text("6×").tag(6.0); Text("20×").tag(20.0) }.pickerStyle(.segmented).accessibilityIdentifier("sim.speed")
                } header: { Text("Simulator") } footer: { Text("Preview any weather on the current location. Choose Snow and a faster accumulation speed to watch piles build on the cards.") }
                Section("About") {
                    Text("For places in the United States and its territories, all forecasts, observations, alerts, forecast discussions and radar imagery come only from the U.S. National Weather Service (api.weather.gov and radar.weather.gov).\n\nFor cities in other countries the NWS has no coverage, so forecasts and city search come from Open-Meteo (open-meteo.com), which blends national weather models such as ECMWF, DWD ICON, GFS and Météo-France. Only the city's coordinates are sent. Alerts and radar are not available there.").font(.footnote)
                }
            }
            .scrollContentBackground(.hidden)
            .navigationTitle("Settings").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() }.accessibilityIdentifier("btn.done") } }
        }
        .accessibilityIdentifier("sheet.settings")
        .onChange(of: model.timelapse, initial: true) { _, v in model.fx.speed = v }
    }
}

struct AlertSheet: View {
    let alert: WeatherAlert, tz: TimeZone
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text(alert.headline).font(.system(size: 17, weight: .semibold))
                    Label(alert.severity + (alert.urgency.isEmpty ? "" : " · " + alert.urgency), systemImage: "exclamationmark.triangle.fill").font(.subheadline).foregroundStyle(.orange)
                    if let e = alert.ends ?? alert.expires { Text("Until \(Fmt.stamp(e, tz))").font(.subheadline) }
                    section("Area", alert.area)
                    section("What", alert.description)
                    if !alert.instruction.isEmpty { section("What to do", alert.instruction) }
                    Text(alert.sender).font(.footnote).foregroundStyle(.secondary)
                }.padding()
            }
            .navigationTitle(alert.event).navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }.accessibilityIdentifier("sheet.alert")
    }
    private func section(_ t: String, _ s: String) -> some View {
        VStack(alignment: .leading, spacing: 4) { Text(t).font(.caption.weight(.bold)).foregroundStyle(.secondary).textCase(.uppercase); Text(s).font(.system(size: 15)).fixedSize(horizontal: false, vertical: true) }
    }
}

struct DiscussionSheet: View {
    let product: DiscussionProduct, tz: TimeZone
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    if let d = product.issued { Text("Issued \(Fmt.stamp(d, tz)) by \(product.office)").font(.footnote).foregroundStyle(.secondary) }
                    Text(product.text.trimmingCharacters(in: .whitespacesAndNewlines)).font(.system(size: 13, design: .monospaced)).textSelection(.enabled)
                }.padding()
            }
            .navigationTitle("Forecast Discussion").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }.accessibilityIdentifier("sheet.discussion")
    }
}
