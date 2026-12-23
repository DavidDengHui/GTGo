import CoreLocation
import MapKit
import SwiftUI

struct RoutePlanningView: View {
    @EnvironmentObject private var model: BlinkModel
    @Environment(\.dismiss) private var dismiss

    @State private var start: Coordinate?
    @State private var destination: Coordinate?
    @State private var waypoints: [Coordinate?] = []
    @State private var activeSlot: ActiveSlot = .destination
    @State private var mode: TravelMode = .driving
    @State private var query = ""
    @State private var results: [MKMapItem] = []
    @State private var isSearching = false
    @State private var searchMessage: String?
    @State private var searchTask: Task<Void, Never>?
    @State private var planned: PlannedRoute?
    @State private var planning = false
    @State private var planningError: String?
    @FocusState private var searchFocused: Bool

    private enum ActiveSlot: Equatable {
        case start
        case destination
        case waypoint(Int)
    }

    var body: some View {
        CompatNavigationStack {
            ScrollView {
                VStack(spacing: 14) {
                    slotsCard
                    modeCard
                    searchCard
                    if let planned {
                        summaryCard(planned)
                    }
                    if let planningError {
                        Text(planningError)
                            .font(.footnote)
                            .foregroundStyle(BlinkTheme.danger)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(14)
                            .blinkGlassPanel(cornerRadius: 18)
                    }
                }
                .padding(16)
            }
            .background(Color(uiColor: .systemGroupedBackground))
            .navigationTitle("路线模拟")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("关闭") { dismiss() }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button(planned == nil ? "规划" : "重新规划") { planRoute() }
                        .font(.body.weight(.semibold))
                        .disabled(!canPlan || planning)
                }
            }
            .onAppear {
                if start == nil { start = model.appliedCoordinate ?? model.selected }
                if destination == nil, model.selected != start { destination = model.selected }
                #if DEBUG
                if ProcessInfo.processInfo.environment["GT_ROUTE_DEMO"] != nil {
                    start = model.selected
                    destination = Coordinate(latitude: model.selected.latitude + 0.012,
                                             longitude: model.selected.longitude + 0.014)
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { planRoute() }
                }
                #endif
            }
            .compatOnChange(of: mode) { _, _ in
                invalidatePlan()
            }
        }
    }

    private var canPlan: Bool {
        guard let start, let destination else { return false }
        return start != destination
    }

    private var slotsCard: some View {
        VStack(spacing: 4) {
            slotRow(.start, badge: "起", tint: BlinkTheme.success, title: "起点", value: start)
            ForEach(Array(waypoints.enumerated()), id: \.offset) { index, coordinate in
                HStack(spacing: 4) {
                    slotRow(.waypoint(index), badge: "途", tint: BlinkTheme.warning,
                            title: "途经点 \(index + 1)", value: coordinate)
                    Button {
                        removeWaypoint(at: index)
                    } label: {
                        Image(systemName: "minus.circle.fill")
                            .font(.system(size: 19))
                            .foregroundStyle(.secondary)
                            .frame(width: 40, height: 40)
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("删除途经点")
                }
            }
            slotRow(.destination, badge: "终", tint: BlinkTheme.danger, title: "终点", value: destination)

            HStack(spacing: 8) {
                Button { addWaypoint() } label: {
                    Label("添加途经点", systemImage: "plus.circle")
                        .font(.footnote.weight(.semibold))
                }
                .buttonStyle(.plain)
                .disabled(waypoints.count >= 5)
                .opacity(waypoints.count >= 5 ? 0.4 : 1)

                Spacer()

                Button { assignSlot(model.selected) } label: {
                    Label("用地图选中点", systemImage: "mappin.and.ellipse")
                        .font(.footnote.weight(.semibold))
                }
                .buttonStyle(.plain)
            }
            .foregroundStyle(BlinkTheme.accent)
            .padding(.horizontal, 12)
            .padding(.top, 6)
            .padding(.bottom, 4)
        }
        .padding(8)
        .blinkGlassPanel(cornerRadius: 24)
        .compatOnChange(of: activeSlot) { _, _ in searchFocused = false }
    }

    private func slotRow(_ slot: ActiveSlot, badge: String, tint: Color,
                         title: String, value: Coordinate?) -> some View {
        Button {
            activeSlot = slot
            searchFocused = true
        } label: {
            HStack(spacing: 12) {
                ZStack {
                    Circle().fill(tint.opacity(0.18)).frame(width: 34, height: 34)
                    Text(badge)
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(tint)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Text(value?.label ?? "未设置，点按后搜索或在地图选点")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(value == nil ? .tertiary : .primary)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
                if activeSlot == slot {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(BlinkTheme.accent)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(activeSlot == slot ? BlinkTheme.accent.opacity(0.10) : .clear,
                        in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var modeCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Picker("交通方式", selection: $mode) {
                ForEach(TravelMode.allCases) { mode in
                    Label(mode.title, systemImage: mode.symbol).tag(mode)
                }
            }
            .pickerStyle(.segmented)

            if mode == .cycling {
                Text("骑行按步行路网规划并模拟。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else if mode == .driving {
                Text("驾车路线模拟，均速约 \(Self.kmhText(mode.baseSpeed))。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                Text("步行路线模拟，均速约 \(Self.kmhText(mode.baseSpeed))。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("基准速度")
                        .font(.caption.weight(.semibold))
                    Spacer()
                    Text(String(format: "%.1f 米/秒 · %@", model.navigationBaseSpeed, Self.kmhText(model.navigationBaseSpeed)))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                Slider(value: $model.navigationBaseSpeed, in: mode.baseSpeed * 0.3...mode.baseSpeed * 3)
                Text("速度含小幅随机漂移，可实时调节。")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            .compatOnChange(of: mode) { _, newMode in
                model.navigationBaseSpeed = newMode.baseSpeed
            }
        }
        .padding(14)
        .blinkGlassPanel(cornerRadius: 22)
        .onAppear {
            model.navigationBaseSpeed = mode.baseSpeed
        }
    }

    private var searchCard: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.secondary)
                TextField("", text: $query,
                          prompt: Text("搜索地点，填入当前选中的栏位").foregroundColor(.secondary))
                    .focused($searchFocused)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.search)
                    .onSubmit { runSearch() }
                    .compatOnChange(of: query) { _, _ in
                        searchTask?.cancel()
                        if searchMessage != nil { searchMessage = nil }
                        if !results.isEmpty { results = [] }
                    }
                if isSearching {
                    ProgressView().controlSize(.small)
                } else {
                    Button { runSearch() } label: {
                        Text("搜索").font(.footnote.weight(.semibold))
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(BlinkTheme.accent)
                    .disabled(query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .padding(.horizontal, 14)
            .frame(height: 46)

            if let searchMessage {
                Divider()
                Text(searchMessage)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12)
            } else if !results.isEmpty {
                Divider()
                VStack(spacing: 0) {
                    ForEach(Array(results.enumerated()), id: \.offset) { index, item in
                        Button { choose(item) } label: {
                            HStack(spacing: 12) {
                                Image(systemName: "mappin")
                                    .font(.system(size: 14, weight: .semibold))
                                    .foregroundStyle(BlinkTheme.accent)
                                    .frame(width: 22)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(item.name ?? "未命名地点")
                                        .font(.subheadline.weight(.semibold))
                                        .lineLimit(1)
                                    if let title = item.placemark.title {
                                        Text(title)
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                            .lineLimit(1)
                                    }
                                }
                                Spacer(minLength: 0)
                            }
                            .padding(.horizontal, 14)
                            .padding(.vertical, 10)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        if index < results.count - 1 {
                            Divider().padding(.leading, 48)
                        }
                    }
                }
            }
        }
        .blinkGlassPanel(cornerRadius: 22)
    }

    private func summaryCard(_ route: PlannedRoute) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Image(systemName: route.mode.symbol)
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(BlinkTheme.accent)
                VStack(alignment: .leading, spacing: 1) {
                    Text(route.mode.title)
                        .font(.subheadline.weight(.semibold))
                    Text("\(Self.distanceText(route.distance)) · 预计 \(Self.durationText(route.estimatedDuration))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }

            Text("沿路线移动，速度随机小幅漂移。")
                .font(.caption)
                .foregroundStyle(.secondary)

            Button {
                dismiss()
                model.startNavigation(route)
            } label: {
                Label("开始模拟", systemImage: "play.fill")
                    .font(.headline)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .contentShape(Capsule())
            }
            .nativeGlassButtonStyle(prominent: true)
            .tint(BlinkTheme.accentFill)
        }
        .padding(16)
        .blinkGlassPanel(cornerRadius: 24)
    }

    private func addWaypoint() {
        guard waypoints.count < 5 else { return }
        waypoints.append(nil)
        activeSlot = .waypoint(waypoints.count - 1)
        invalidatePlan()
    }

    private func removeWaypoint(at index: Int) {
        guard waypoints.indices.contains(index) else { return }
        waypoints.remove(at: index)
        if case .waypoint(let active) = activeSlot {
            if active == index {
                activeSlot = .destination
            } else if active > index {
                activeSlot = .waypoint(active - 1)
            }
        }
        invalidatePlan()
    }

    private func assignSlot(_ coordinate: Coordinate) {
        guard coordinate.isValid else { return }
        switch activeSlot {
        case .start:
            start = coordinate
        case .destination:
            destination = coordinate
        case .waypoint(let index):
            guard waypoints.indices.contains(index) else { return }
            waypoints[index] = coordinate
        }
        query = ""
        results = []
        searchMessage = nil
        searchFocused = false
        invalidatePlan()
        advanceSlot()
    }

    private func advanceSlot() {
        if case .start = activeSlot, destination == nil {
            activeSlot = .destination
        } else if case .destination = activeSlot,
                  let index = waypoints.firstIndex(where: { $0 == nil }) {
            activeSlot = .waypoint(index)
        }
    }

    private func invalidatePlan() {
        planned = nil
        planningError = nil
    }

    private func runSearch() {
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        if let coordinate = queryCoordinate(text) {
            assignSlot(coordinate)
            return
        }
        searchTask?.cancel()
        isSearching = true
        searchMessage = nil
        results = []
        let request = MKLocalSearch.Request()
        request.naturalLanguageQuery = text
        let center = (start ?? model.selected).mapCoordinate
        request.region = MKCoordinateRegion(center: center,
                                            latitudinalMeters: 60_000,
                                            longitudinalMeters: 60_000)
        searchTask = Task { @MainActor in
            do {
                let response = try await MKLocalSearch(request: request).start()
                guard !Task.isCancelled else { return }
                results = Array(response.mapItems.prefix(6))
                if results.isEmpty { searchMessage = "未找到地点，试试城市或坐标。" }
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled else { return }
                searchMessage = "搜索暂时不可用，请稍后重试。"
            }
            isSearching = false
        }
    }

    private func queryCoordinate(_ text: String) -> Coordinate? {
        let lower = text.lowercased()
        for prefix in ["wgs:", "wgs84:", "gps:"] where lower.hasPrefix(prefix) {
            guard let wgs = Coordinate.parse(String(text.dropFirst(prefix.count))) else { return nil }
            return CoordinateTransform.wgs84ToGcj02(wgs)
        }
        return Coordinate.parse(text)
    }

    private func choose(_ item: MKMapItem) {
        let coordinate = Coordinate(latitude: item.placemark.coordinate.latitude,
                                    longitude: item.placemark.coordinate.longitude)
        guard coordinate.isValid else { return }
        assignSlot(coordinate)
    }

    private func planRoute() {
        guard let start, let destination else { return }
        var points: [Coordinate] = [start]
        for waypoint in waypoints.compactMap({ $0 }) {
            if points.last != waypoint { points.append(waypoint) }
        }
        if points.last != destination { points.append(destination) }
        guard points.count >= 2 else {
            planningError = "起点和终点不能是同一个位置。"
            return
        }
        searchFocused = false
        planning = true
        planningError = nil
        planned = nil
        Task { @MainActor in
            do {
                planned = try await RoutePlanner.plan(points: points, mode: mode)
            } catch {
                planningError = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            }
            planning = false
        }
    }

    private static func distanceText(_ meters: Double) -> String {
        meters >= 1000 ? String(format: "%.1f 公里", meters / 1000) : String(format: "%.0f 米", meters)
    }

    private static func durationText(_ seconds: TimeInterval) -> String {
        let minutes = max(1, Int((seconds / 60).rounded()))
        if minutes >= 60 {
            return "\(minutes / 60) 小时 \(minutes % 60) 分钟"
        }
        return "\(minutes) 分钟"
    }

    private static func kmhText(_ metersPerSecond: Double) -> String {
        String(format: "%.0f 公里/时", metersPerSecond * 3.6)
    }
}