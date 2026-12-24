import CoreLocation
import MapKit
import SwiftUI
import UIKit

struct MapScreen: View {
    @EnvironmentObject private var model: BlinkModel
    @Environment(\.colorScheme) private var colorScheme
    @State private var legacyRegion: MKCoordinateRegion = MapScreen.region(around: .beijing)
    @State private var mapFocus: MapFocusRequest?
    @State private var didAppear = false
    @State private var query = ""
    @State private var results: [MKMapItem] = []
    @State private var searchMessage: String?
    @State private var isSearching = false
    @State private var searchTask: Task<Void, Never>?
    @State private var geocodeTask: Task<Void, Never>?
    @State private var showCoordinateEntry = false
    @State private var showSavedPlaces = false
    @State private var showRoutePlanning = false
    @FocusState private var searchFocused: Bool

    var body: some View {
        ZStack {
            map
            overlay
        }
        .ignoresSafeArea(.container, edges: .top)
        .background(Color(uiColor: .systemBackground))
        .sheet(isPresented: $showCoordinateEntry) {
            CoordinateEntryView { coordinate, name in
                select(coordinate, name: name, focus: true)
            }
        }
        .sheet(isPresented: $showSavedPlaces) {
            SavedPlacesView(model: model) { place in
                select(place.coordinate, name: place.name, focus: true)
            }
        }
        .sheet(isPresented: $showRoutePlanning) {
            RoutePlanningView()
                .environmentObject(model)
                .compatSheetDragIndicator()
        }
        .sheet(isPresented: $model.showCellularSetup) {
            CellularSetupView()
                .compatSheetDragIndicator()
        }
        .alert("操作未完成", isPresented: Binding(
            get: { model.errorMessage != nil },
            set: { if !$0 { model.errorMessage = nil } }
        )) {
            if model.tunnelState == .offline || !model.pairing.hasPairing {
                Button("打开设置") {
                    model.errorMessage = nil
                    AppRouter.shared.goToLocationSettings()
                }
            }
            Button("好", role: .cancel) { model.errorMessage = nil }
        } message: {
            Text(model.errorMessage ?? "")
        }
        .alert("需要 LocalDevVPN", isPresented: $model.showVPNInstallPrompt) {
            Button("去 App Store 安装") { model.openLocalDevVPNStore() }
            Button("稍后", role: .cancel) {}
        } message: {
            Text("无法唤起 LocalDevVPN，请确认已安装。")
        }
        .onAppear {
            guard !didAppear else { return }
            didAppear = true
            focusMap(on: model.selected, meters: 2_200, animated: false)
            if !model.pairing.hasPairing {
                var stay = false
                #if DEBUG
                let env = ProcessInfo.processInfo.environment
                stay = env["GT_SEARCH_FOCUS"] != nil || env["GT_LOCATE_ICONS"] != nil || env["GT_STAY_MAP"] != nil
                #endif
                if !stay {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                        AppRouter.shared.goToLocationSettings()
                    }
                }
            }
            #if DEBUG
            let env = ProcessInfo.processInfo.environment
            if env["GT_SEARCH_FOCUS"] != nil {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
                    searchFocused = env["GT_MAP_SEARCH_SUBMIT"] == nil
                    query = "广州南站"
                    if env["GT_MAP_SEARCH_SUBMIT"] != nil {
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { runSearch() }
                    }
                }
            }
            if env["GT_MAP_DEMO_ROUTE"] != nil {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { model.installDebugDemoRoute() }
            }
            if env["GT_MAP_FAVORITE"] != nil, model.favorites.isEmpty {
                model.toggleFavorite()
            }
            if let sheet = env["GT_MAP_SHEET"] {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
                    switch sheet {
                    case "coordinate": showCoordinateEntry = true
                    case "saved": showSavedPlaces = true
                    case "route": showRoutePlanning = true
                    case "cellular": model.showCellularSetup = true
                    default: break
                    }
                }
            }
            #endif
        }
        .compatOnChange(of: model.appliedCoordinate) { _, new in
            guard let new else { return }
            if model.isNavigating {
                focusMap(on: new, meters: navigationFollowMeters, animated: true)
                return
            }
            guard hypot(model.joystickVector.width, model.joystickVector.height) > 0.08 else { return }
            focusMap(on: new, meters: 2_200, animated: true)
        }
        .compatOnChange(of: model.isNavigating) { _, navigating in
            guard navigating, let coordinate = model.appliedCoordinate else { return }
            focusMap(on: coordinate, meters: navigationFollowMeters, animated: true)
        }
    }

    private var navigationFollowMeters: CLLocationDistance {
        switch model.activeRoute?.mode {
        case .walking: return 600
        case .cycling: return 1_200
        case .driving: return 2_500
        case nil: return 1_500
        }
    }

    @ViewBuilder
    private var map: some View {
        if #available(iOS 17.0, *) {
            ModernMapPanel(model: model, focusRequest: mapFocus) { coordinate in
                select(coordinate, name: nil, focus: false)
            }
            .ignoresSafeArea()
        } else {
            LegacyMapView(
                region: $legacyRegion,
                selected: model.selected,
                applied: model.appliedCoordinate,
                route: model.activeRoute,
                onTap: { coordinate in
                    select(coordinate, name: nil, focus: false)
                }
            )
            .ignoresSafeArea()
        }
    }

    private var overlay: some View {
        VStack(spacing: 12) {
            topBar
            if showsSearchPanel {
                resultsPanel
                    .layoutPriority(1)
            }
            if !model.pairing.hasPairing || model.tunnelState == .offline {
                connectionBanner
            }
            if model.cellularFlow {
                cellularAdviceBanner
            }
            if model.cellularFlow && model.cellularManual {
                manualCellularBanner
            }
            Spacer(minLength: 0)
            if let prompt = model.cellularPrompt {
                cellularPromptCard(prompt)
            }
            if let activity = model.activityText {
                HStack(spacing: 10) {
                    ProgressView()
                        .controlSize(.small)
                    Text(activity)
                        .font(.subheadline.weight(.medium))
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .blinkGlassPanel(cornerRadius: 18)
                .transition(.opacity)
                .allowsHitTesting(false)
            }
            if !showsSearchPanel {
                mapControls
                bottomCard
            }
        }
        .padding(.horizontal, 14)
        .padding(.top, 54)
        .padding(.bottom, 8)
    }

    private var searchActive: Bool {
        searchFocused || !query.isEmpty || isSearching || !results.isEmpty || searchMessage != nil
    }

    private var showsSearchPanel: Bool {
        isSearching || !results.isEmpty || searchMessage != nil
    }

    private var topBar: some View {
        HStack(spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
                TextField("搜索地点或输入坐标", text: $query,
                          prompt: Text("搜索地点或输入坐标")
                            .foregroundColor(colorScheme == .dark ? Color.white.opacity(0.75) : Color.secondary))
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
                }
            }
            .padding(.horizontal, 14)
            .frame(height: 50)
            .blinkGlassCapsule(tint: colorScheme == .dark ? Color.black.opacity(0.16) : Color.white.opacity(0.10), interactive: true)

            if searchActive {
                MapCircleButton(icon: "xmark", label: "取消搜索") {
                    cancelSearch()
                }
                .transition(.scale.combined(with: .opacity))
            }
        }
        .animation(.snappy(duration: 0.28), value: searchActive)
    }

    private func cancelSearch() {
        searchFocused = false
        searchTask?.cancel()
        isSearching = false
        query = ""
        results = []
        searchMessage = nil
    }

    @ViewBuilder
    private var resultsPanel: some View {
        VStack(spacing: 0) {
            if let searchMessage {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    Text(searchMessage).font(.subheadline).foregroundStyle(.secondary)
                    Spacer(minLength: 0)
                }
                .padding(14)
            } else if results.isEmpty {
                HStack(spacing: 10) {
                    ProgressView().controlSize(.small)
                    Text("正在搜索…").font(.subheadline).foregroundStyle(.secondary)
                    Spacer()
                }
                .padding(14)
            } else {
                ScrollView {
                    VStack(spacing: 0) {
                        ForEach(Array(results.enumerated()), id: \.offset) { index, item in
                            Button { choose(item) } label: {
                                HStack(spacing: 12) {
                                    Image(systemName: "mappin")
                                        .font(.system(size: 14, weight: .semibold))
                                        .frame(width: 24)
                                        .foregroundStyle(BlinkTheme.accent)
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
                                .padding(.vertical, 11)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            if index < results.count - 1 {
                                Divider().padding(.leading, 50)
                            }
                        }
                    }
                }
                .frame(height: min(CGFloat(results.count) * 62, 280))
            }
        }
        .blinkGlassPanel(cornerRadius: 22)
    }

    private var cellularAdviceBanner: some View {
        HStack(spacing: 9) {
            Image(systemName: "wifi")
                .foregroundStyle(BlinkTheme.warning)
            Text("使用 Wi-Fi 更稳定")
                .font(.footnote.weight(.medium))
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .blinkGlassPanel(cornerRadius: 16, tint: BlinkTheme.warning.opacity(0.14))
    }

    @ViewBuilder
    private var manualCellularBanner: some View {
        if NetworkStatus.cellularDataOn {
            bannerLine(model.isNavigating
                       ? "数据开：暂停下发，关数据后恢复"
                       : "数据开：暂停下发，关数据后恢复", color: BlinkTheme.danger)
        } else if model.isSimulating {
            bannerLine("数据关：可连续改点，点恢复退出", color: BlinkTheme.warning)
        }
    }

    private func bannerLine(_ text: String, color: Color) -> some View {
        Text(text)
            .font(.footnote.weight(.semibold))
            .foregroundStyle(color)
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .blinkGlassPanel(cornerRadius: 16, tint: color.opacity(0.14))
    }

    private func cellularPromptCard(_ text: String) -> some View {
        VStack(spacing: 14) {
            HStack(spacing: 18) {
                Label(model.cellularPromptOff ? "当前：开" : "当前：关", systemImage: "cellularbars")
                    .font(.headline)
                    .foregroundStyle(model.cellularPromptOff ? BlinkTheme.success : .secondary)
                Image(systemName: "arrow.right")
                    .font(.title3.weight(.bold))
                    .foregroundStyle(BlinkTheme.danger)
                Label(model.cellularPromptOff ? "目标：关" : "目标：开", systemImage: "cellularbars")
                    .font(.headline)
                    .foregroundStyle(model.cellularPromptOff ? .secondary : BlinkTheme.success)
            }
            Text(text)
                .font(.title3.weight(.bold))
                .foregroundStyle(BlinkTheme.danger)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            Text("下拉控制中心点按蜂窝数据图标")
                .font(.footnote.weight(.medium))
                .foregroundStyle(.primary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 18)
        .padding(.horizontal, 16)
        .blinkGlassPanel(cornerRadius: 22, tint: BlinkTheme.danger.opacity(0.24))
    }

    private var connectionBanner: some View {
        Button {
            searchFocused = false
            if model.pairing.hasPairing {
                model.checkLoopback()
            } else {
                AppRouter.shared.goToLocationSettings()
            }
        } label: {
            HStack(spacing: 11) {
                Image(systemName: model.pairing.hasPairing
                      ? (cellularRouteBlocked ? "antenna.radiowaves.left.and.right.slash" : "wifi.exclamationmark")
                      : "link.badge.plus")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(cellularRouteBlocked ? BlinkTheme.danger : BlinkTheme.warning)
                VStack(alignment: .leading, spacing: 1) {
                    Text(bannerTitle)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(cellularRouteBlocked ? BlinkTheme.danger : .primary)
                    Text(bannerSubtitle)
                        .font(.caption)
                        .foregroundStyle(cellularRouteBlocked ? BlinkTheme.danger.opacity(0.85) : .secondary)
                }
                Spacer(minLength: 0)
                if model.pairing.hasPairing {
                    Button("设置") {
                        searchFocused = false
                        AppRouter.shared.goToLocationSettings()
                    }
                    .font(.caption.weight(.semibold))
                    .buttonStyle(.borderless)
                } else {
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.tertiary)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 11)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .blinkGlassPanel(cornerRadius: 18, tint: (cellularRouteBlocked ? BlinkTheme.danger : BlinkTheme.warning).opacity(0.16))
    }

    private var cellularRouteBlocked: Bool {
        model.pairing.hasPairing
            && model.loopbackMode == .thirdParty
            && NetworkStatus.isCellularOnlyWithData
    }

    private var bannerTitle: String {
        if let activity = model.activityText { return activity }
        if model.isPreparingLoopback {
            return model.loopbackMode == .thirdParty ? "正在连接 LocalDevVPN…" : "正在检测回环…"
        }
        guard model.pairing.hasPairing else { return "尚未完成设备配对" }
        if cellularRouteBlocked { return "蜂窝数据挡住三方回环路" }
        return model.loopbackMode == .local ? "本地回环不可用" : "三方回环未连接"
    }

    private var bannerSubtitle: String {
        guard model.pairing.hasPairing else { return "点按配对或导入文件" }
        if cellularRouteBlocked {
            return "关闭蜂窝数据后重试"
        }
        if model.loopbackMode == .local {
            if !LocalLoopback.hasUsableInterface { return "需连接 Wi-Fi 或开启个人热点" }
            return "点按检测回环"
        }
        return "点按连接 LocalDevVPN"
    }

    private var mapControls: some View {
        HStack(alignment: .bottom) {
            if model.isSimulating && !model.isNavigating {
                joystickPanel
            }
            Spacer()
            VStack(spacing: 10) {
                MapCircleButton(icon: "arrow.triangle.turn.up.right.diamond.fill", label: "路线模拟") {
                    searchFocused = false
                    showRoutePlanning = true
                }
                MapCircleButton(icon: "scope", label: "回到我的位置") { locateMe() }
                MapCircleButton(icon: "number", label: "输入坐标") {
                    searchFocused = false
                    showCoordinateEntry = true
                }
                MapCircleButton(icon: "bookmark.fill", label: "收藏地点") {
                    searchFocused = false
                    showSavedPlaces = true
                }
            }
        }
    }

    private var joystickPanel: some View {
        VStack(spacing: 8) {
            Text(speedText)
                .font(.caption2.weight(.semibold).monospacedDigit())
                .foregroundStyle(.secondary)
            Slider(value: speedBinding, in: 0...1)
                .frame(width: 116)
                .tint(BlinkTheme.accent)
            JoystickPad(vector: $model.joystickVector)
        }
        .padding(10)
        .blinkGlassPanel(cornerRadius: 26)
        .accessibilityElement(children: .contain)
    }

    private var speedText: String {
        model.joystickSpeed < 1
            ? String(format: "%.2f 米/秒", model.joystickSpeed)
            : String(format: "%.1f 米/秒", model.joystickSpeed)
    }

    private var speedBinding: Binding<Double> {
        Binding(
            get: { log(model.joystickSpeed / 0.05) / log(2000) },
            set: { model.joystickSpeed = 0.05 * pow(2000, min(max($0, 0), 1)) }
        )
    }

    private var bottomCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    if model.isSimulating, model.appliedCoordinate != model.selected {
                        Text("待传送")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(BlinkTheme.warning)
                    }
                    Text(model.isNavigating ? "路线模拟" : model.selectedName)
                        .font(.title3.weight(.bold))
                        .lineLimit(2)
                    if model.isNavigating, let route = model.activeRoute {
                        Text("\(route.mode.title) · \(Self.distanceText(model.navigationRemaining)) 剩余")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    } else {
                        Text(model.selected.label)
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 0)
                Button {
                    withAnimation(.snappy) { model.toggleFavorite() }
                } label: {
                    Image(systemName: model.isFavorite ? "star.fill" : "star")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(model.isFavorite ? BlinkTheme.warning : .secondary)
                        .frame(width: 42, height: 42)
                        .contentShape(Circle())
                }
                .nativeGlassButtonStyle()
                .compatCircleButtonBorder()
                .accessibilityLabel(model.isFavorite ? "取消收藏" : "收藏此地点")
            }

            if model.isNavigating {
                navigationStatus
            } else if model.isSimulating {
                sessionRow
            }

            HStack(spacing: 10) {
                if model.isSimulating {
                    Button { model.restore() } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "arrow.uturn.backward")
                            Text("恢复")
                        }
                        .font(.subheadline.weight(.semibold))
                        .frame(height: 44)
                        .padding(.horizontal, 14)
                        .contentShape(Rectangle())
                    }
                    .nativeGlassButtonStyle()
                    .disabled(model.isBusy || model.pairing.isBusy)
                    .accessibilityLabel("恢复真实定位")
                }

                if model.isNavigating {
                    Button { model.stopNavigation() } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "stop.fill")
                            Text("停止路线").font(.headline)
                        }
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .nativeGlassButtonStyle(prominent: true)
                    .tint(BlinkTheme.dangerFill)
                    .accessibilityLabel("停止路线模拟")
                } else {
                    Button {
                        searchFocused = false
                        model.apply()
                    } label: {
                        HStack(spacing: 8) {
                            if model.isBusy {
                                ProgressView().tint(.white)
                            } else {
                                Image(systemName: model.isSimulating ? "arrow.triangle.2.circlepath" : "location.fill")
                            }
                            Text(primaryTitle).font(.headline)
                        }
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .nativeGlassButtonStyle(prominent: true)
                    .tint(BlinkTheme.accentFill)
                    .disabled(model.isBusy || model.pairing.isBusy)
                }

                if model.isSimulating && !model.isNavigating {
                    Button { openWorkbench() } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "square.grid.2x2")
                            Text("工作台")
                        }
                        .font(.subheadline.weight(.semibold))
                        .frame(height: 44)
                        .padding(.horizontal, 14)
                        .contentShape(Rectangle())
                    }
                    .nativeGlassButtonStyle()
                    .accessibilityLabel("打开广铁通工作台")
                }
            }

            if model.isSimulating && !model.monitor.canRunInBackground {
                Button { openSystemSettings() } label: {
                    Label("后台模拟需「始终」定位权限", systemImage: "exclamationmark.triangle.fill")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(BlinkTheme.warning)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(16)
        .blinkGlassPanel(cornerRadius: 28)
    }

    private var navigationStatus: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 9) {
                PulseDot(color: model.isNavigationPaused ? BlinkTheme.warning : BlinkTheme.success)
                VStack(alignment: .leading, spacing: 1) {
                    Text(model.isNavigationPaused ? "路线模拟已暂停" : "正在模拟路线")
                        .font(.subheadline.weight(.semibold))
                    if let route = model.activeRoute {
                        Text("\(route.mode.title) · 已完成 \(Int(model.navigationProgress * 100))% · 预计还需 \(Self.durationText(model.navigationRemaining / max(model.navigationBaseSpeed, 0.1)))")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 0)
                Text(String(format: "%.1f 公里/时", model.navigationSpeed * 3.6))
                    .font(.caption.weight(.semibold).monospacedDigit())
            }
            ProgressView(value: model.navigationProgress)
                .tint(BlinkTheme.accent)
            HStack(spacing: 8) {
                Image(systemName: "speedometer")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Slider(value: $model.navigationBaseSpeed,
                       in: (model.activeRoute?.mode.baseSpeed ?? 1.35) * 0.3...(model.activeRoute?.mode.baseSpeed ?? 1.35) * 3)
                Text(String(format: "%.1f 米/秒", model.navigationBaseSpeed))
                    .font(.caption.monospacedDigit())
                    .frame(width: 70, alignment: .trailing)
            }
            Button { model.toggleNavigationPause() } label: {
                Label(model.isNavigationPaused ? "继续" : "暂停",
                      systemImage: model.isNavigationPaused ? "play.fill" : "pause.fill")
                    .font(.footnote.weight(.semibold))
            }
            .nativeGlassButtonStyle()
        }
    }

    private var sessionRow: some View {
        HStack(spacing: 9) {
            PulseDot(color: BlinkTheme.success)
            VStack(alignment: .leading, spacing: 1) {
                Text("正在模拟定位")
                    .font(.subheadline.weight(.semibold))
                if let applied = model.appliedCoordinate {
                    Text(applied.label)
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 0)
            Text("每 5 秒保持")
                .font(.caption2)
                .foregroundStyle(.tertiary)
        }
    }

    private func openWorkbench() {
        if EmobileDeepLinks.open(path: "/mobile/uk/application") { return }
        if !EmobileDeepLinks.openApp() {
            model.errorMessage = "未检测到广铁通。"
        }
    }

    private var primaryTitle: String {
        guard model.isSimulating else { return "传送到此处" }
        return model.appliedCoordinate == model.selected ? "重新传送" : "传送到此处"
    }

    private func runSearch() {
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        searchFocused = false
        if let coordinate = queryCoordinate(text) {
            select(coordinate, name: nil, focus: true)
            return
        }
        searchTask?.cancel()
        isSearching = true
        searchMessage = nil
        results = []
        let request = MKLocalSearch.Request()
        request.naturalLanguageQuery = text
        request.region = MKCoordinateRegion(center: model.selected.mapCoordinate,
                                            latitudinalMeters: 60_000,
                                            longitudinalMeters: 60_000)
        searchTask = Task { @MainActor in
            do {
                let response = try await MKLocalSearch(request: request).start()
                guard !Task.isCancelled else { return }
                results = Array(response.mapItems.prefix(8))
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
        let name = item.name
        query = name ?? ""
        select(coordinate, name: name, focus: true)
    }

    private func select(_ coordinate: Coordinate, name: String?, focus: Bool) {
        guard coordinate.isValid else { return }
        searchFocused = false
        searchTask?.cancel()
        isSearching = false
        results = []
        searchMessage = nil
        model.select(coordinate, name: name)
        if focus {
            focusMap(on: coordinate, meters: 2_200, animated: true)
        }
        if name == nil { reverseGeocode(coordinate) }
    }

    private func reverseGeocode(_ coordinate: Coordinate) {
        geocodeTask?.cancel()
        let target = coordinate
        geocodeTask = Task { @MainActor in
            let geocoder = CLGeocoder()
            do {
                let placemarks = try await geocoder.reverseGeocodeLocation(
                    CLLocation(latitude: target.latitude, longitude: target.longitude))
                guard !Task.isCancelled, model.selected == target,
                      let placemark = placemarks.first else { return }
                let parts = [placemark.name, placemark.locality, placemark.subLocality, placemark.administrativeArea]
                    .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
                    .filter { !$0.isEmpty }
                var seen = Set<String>()
                let name = parts.filter { seen.insert($0).inserted }.prefix(2).joined(separator: " ")
                if !name.isEmpty { model.select(target, name: name) }
            } catch {
                // Keep the coordinate label when reverse geocoding is unavailable.
            }
        }
    }

    private func locateMe() {
        searchFocused = false
        Task { @MainActor in
            let coordinate = await LocationRequester().locate()
            guard let coordinate else {
                model.errorMessage = "无法定位，请允许通广铁使用定位。"
                return
            }
            select(coordinate, name: nil, focus: true)
        }
    }

    private func openSystemSettings() {
        guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
        UIApplication.shared.open(url)
    }

    private func focusMap(on coordinate: Coordinate, meters: CLLocationDistance, animated: Bool) {
        legacyRegion = Self.region(around: coordinate, meters: meters)
        mapFocus = MapFocusRequest(coordinate: coordinate, meters: meters, animated: animated)
    }

    fileprivate static func region(around coordinate: Coordinate,
                               meters: CLLocationDistance = 2_200) -> MKCoordinateRegion {
        MKCoordinateRegion(center: coordinate.mapCoordinate,
                           latitudinalMeters: meters,
                           longitudinalMeters: meters)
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
}

/// MapScreen 向现代/旧版地图传递的聚焦请求。
struct MapFocusRequest: Equatable {
    let id = UUID()
    let coordinate: Coordinate
    let meters: CLLocationDistance
    let animated: Bool

    static func == (lhs: MapFocusRequest, rhs: MapFocusRequest) -> Bool {
        lhs.id == rhs.id
    }
}

@available(iOS 17.0, *)
private struct ModernMapPanel: View {
    @ObservedObject var model: BlinkModel
    let focusRequest: MapFocusRequest?
    let onTap: (Coordinate) -> Void
    @State private var camera: MapCameraPosition = .region(MapScreen.region(around: .beijing))
    @State private var appliedFocusID: UUID?

    private func applyFocus(_ request: MapFocusRequest?) {
        guard let request, appliedFocusID != request.id else { return }
        appliedFocusID = request.id
        let target = MKCoordinateRegion(center: request.coordinate.mapCoordinate,
                                        latitudinalMeters: request.meters,
                                        longitudinalMeters: request.meters)
        if request.animated {
            withAnimation(.easeInOut(duration: 0.45)) {
                camera = .region(target)
            }
        } else {
            camera = .region(target)
        }
    }

    var body: some View {
        MapReader { proxy in
            Map(position: $camera) {
                if let route = model.activeRoute {
                    MapPolyline(coordinates: route.points.map(\.mapCoordinate))
                        .stroke(BlinkTheme.accent.opacity(0.85), lineWidth: 5)
                    if let origin = route.points.first {
                        Marker("起点", systemImage: "flag.fill", coordinate: origin.mapCoordinate)
                            .tint(BlinkTheme.success)
                    }
                    if let finish = route.points.last {
                        Marker("终点", systemImage: "flag.checkered", coordinate: finish.mapCoordinate)
                            .tint(BlinkTheme.danger)
                    }
                }
                Annotation("", coordinate: model.selected.mapCoordinate) {
                    Image(systemName: (model.isSimulating && model.appliedCoordinate == model.selected) ? "checkmark.circle.fill" : "location.circle.fill")
                        .font(.system(size: 32, weight: .semibold))
                        .foregroundStyle((model.isSimulating && model.appliedCoordinate == model.selected) ? BlinkTheme.success : BlinkTheme.accent)
                        .allowsHitTesting(false)
                }
                if let applied = model.appliedCoordinate, applied != model.selected {
                    Annotation("", coordinate: applied.mapCoordinate) {
                        Image(systemName: "location.fill")
                            .font(.system(size: 22, weight: .semibold))
                            .foregroundStyle(BlinkTheme.success)
                            .allowsHitTesting(false)
                    }
                }
            }
            .mapStyle(.standard(elevation: .flat))
            .ignoresSafeArea()
            .gesture(
                SpatialTapGesture()
                    .onEnded { value in
                        guard let location = proxy.convert(value.location, from: .local) else { return }
                        let coordinate = Coordinate(latitude: location.latitude, longitude: location.longitude)
                        guard coordinate.isValid else { return }
                        onTap(coordinate)
                    }
            )
            .onAppear { applyFocus(focusRequest) }
            .compatOnChange(of: focusRequest) { _, request in
                applyFocus(request)
            }
        }
    }
}

// MARK: - iOS 15 MapKit fallback

private final class LegacyMapPoint: NSObject, MKAnnotation {
    enum Kind { case selected, applied, start, finish }
    let coordinate: CLLocationCoordinate2D
    let title: String?
    let kind: Kind

    init(coordinate: CLLocationCoordinate2D, title: String?, kind: Kind) {
        self.coordinate = coordinate
        self.title = title
        self.kind = kind
    }
}

private struct LegacyMapView: UIViewRepresentable {
    @Binding var region: MKCoordinateRegion
    let selected: Coordinate
    let applied: Coordinate?
    let route: PlannedRoute?
    let onTap: (Coordinate) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onTap: onTap)
    }

    func makeUIView(context: Context) -> MKMapView {
        let mapView = MKMapView(frame: .zero)
        mapView.delegate = context.coordinator
        mapView.showsUserLocation = false
        mapView.pointOfInterestFilter = .excludingAll
        mapView.setRegion(region, animated: false)
        context.coordinator.mapView = mapView
        let tap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handleTap(_:)))
        tap.cancelsTouchesInView = false
        mapView.addGestureRecognizer(tap)
        return mapView
    }

    func updateUIView(_ mapView: MKMapView, context: Context) {
        context.coordinator.onTap = onTap
        let target = region
        if context.coordinator.lastRegion == nil || !Self.sameRegion(target, context.coordinator.lastRegion!) {
            context.coordinator.lastRegion = target
            mapView.setRegion(target, animated: true)
        }

        var points: [LegacyMapPoint] = [
            LegacyMapPoint(coordinate: selected.mapCoordinate, title: "当前选择", kind: .selected)
        ]
        if let applied, applied != selected {
            points.append(LegacyMapPoint(coordinate: applied.mapCoordinate, title: "当前位置", kind: .applied))
        }
        if let route, let first = route.points.first, let last = route.points.last {
            points.append(LegacyMapPoint(coordinate: first.mapCoordinate, title: "起点", kind: .start))
            points.append(LegacyMapPoint(coordinate: last.mapCoordinate, title: "终点", kind: .finish))
        }
        mapView.removeAnnotations(mapView.annotations)
        mapView.addAnnotations(points)
        mapView.removeOverlays(mapView.overlays)
        if let route, route.points.count > 1 {
            let coords = route.points.map(\.mapCoordinate)
            let polyline = MKPolyline(coordinates: coords, count: coords.count)
            mapView.addOverlay(polyline)
        }
    }

    private static func sameRegion(_ a: MKCoordinateRegion, _ b: MKCoordinateRegion) -> Bool {
        abs(a.center.latitude - b.center.latitude) < 1e-7 &&
        abs(a.center.longitude - b.center.longitude) < 1e-7 &&
        abs(a.span.latitudeDelta - b.span.latitudeDelta) < 1e-7 &&
        abs(a.span.longitudeDelta - b.span.longitudeDelta) < 1e-7
    }

    final class Coordinator: NSObject, MKMapViewDelegate {
        weak var mapView: MKMapView?
        var onTap: (Coordinate) -> Void
        var lastRegion: MKCoordinateRegion?

        init(onTap: @escaping (Coordinate) -> Void) {
            self.onTap = onTap
        }

        @objc func handleTap(_ gesture: UITapGestureRecognizer) {
            guard let mapView else { return }
            let point = gesture.location(in: mapView)
            let coordinate = mapView.convert(point, toCoordinateFrom: mapView)
            let value = Coordinate(latitude: coordinate.latitude, longitude: coordinate.longitude)
            guard value.isValid else { return }
            onTap(value)
        }

        func mapView(_ mapView: MKMapView, viewFor annotation: MKAnnotation) -> MKAnnotationView? {
            guard let point = annotation as? LegacyMapPoint else { return nil }
            let identifier = "gtgo.legacy.point"
            let view = (mapView.dequeueReusableAnnotationView(withIdentifier: identifier) as? MKMarkerAnnotationView)
                ?? MKMarkerAnnotationView(annotation: point, reuseIdentifier: identifier)
            view.annotation = point
            view.canShowCallout = false
            switch point.kind {
            case .selected:
                view.markerTintColor = UIColor(BlinkTheme.accent)
                view.glyphImage = UIImage(systemName: "location.circle.fill")
            case .applied:
                view.markerTintColor = UIColor(BlinkTheme.success)
                view.glyphImage = UIImage(systemName: "location.fill")
            case .start:
                view.markerTintColor = UIColor(BlinkTheme.success)
                view.glyphImage = UIImage(systemName: "flag.fill")
            case .finish:
                view.markerTintColor = UIColor(BlinkTheme.danger)
                view.glyphImage = UIImage(systemName: "flag.checkered")
            }
            return view
        }

        func mapView(_ mapView: MKMapView, rendererFor overlay: MKOverlay) -> MKOverlayRenderer {
            if let polyline = overlay as? MKPolyline {
                let renderer = MKPolylineRenderer(polyline: polyline)
                renderer.strokeColor = UIColor(BlinkTheme.accent).withAlphaComponent(0.85)
                renderer.lineWidth = 5
                return renderer
            }
            return MKOverlayRenderer(overlay: overlay)
        }
    }
}
