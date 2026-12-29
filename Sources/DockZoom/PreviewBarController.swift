//
//  PreviewBarController.swift
//  DockZoom
//
//  悬停预览条：无边框浮窗（popUpMenu 层级）+ SwiftUI 缩略图卡片。
//  卡片点击 → 最小化/恢复该窗口；鼠标离开图标与预览条 0.35s 后自动收起。
//

import Cocoa
import SwiftUI

struct PreviewItem: Identifiable {
    let id: UInt32                    // CGWindowID
    let title: String
    let isMinimized: Bool
    var image: NSImage?
}

final class PreviewBarModel: ObservableObject {
    @Published var items: [PreviewItem] = []
    @Published var needsPermission = false
    private(set) var generation = 0

    @discardableResult
    func beginLoad() -> Int {
        generation &+= 1
        return generation
    }

    func apply(image: NSImage?, to id: CGWindowID, generation: Int) {
        guard generation == self.generation, let i = items.firstIndex(where: { $0.id == id }) else { return }
        items[i].image = image
    }
}

final class PreviewBarController {
    static let shared = PreviewBarController()

    let model = PreviewBarModel()
    private var window: NSPanel?
    private var currentAppPID: pid_t?
    private var currentIconRect: CGRect = .zero
    private var dismissWork: DispatchWorkItem?
    private let imageQueue: OperationQueue = {
        let queue = OperationQueue()
        queue.name = "com.dockzoom.preview-images"
        queue.maxConcurrentOperationCount = 2
        queue.qualityOfService = .userInitiated
        return queue
    }()

    private let cardWidth: CGFloat = 136
    private let barHeight: CGFloat = 140

    private init() {
        // 注意：必须是 NSPanel（NSWindow 不支持 nonactivatingPanel 样式）
        let w = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 300, height: barHeight),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        w.level = .popUpMenu
        w.isOpaque = false
        w.backgroundColor = .clear
        w.hasShadow = true
        w.isMovable = false
        w.collectionBehavior = [.canJoinAllSpaces, .transient]
        w.contentView = NSHostingView(rootView: PreviewBarView(model: model))
        window = w
    }

    // MARK: - 显示 / 隐藏

    func keepVisible(for pid: pid_t) -> Bool {
        guard currentAppPID == pid, window?.isVisible == true else { return false }
        cancelDismiss()
        return true
    }

    private func buildItems(for app: NSRunningApplication) -> [PreviewItem] {
        WindowThumbnailService.shared.windows(for: app)
            .filter { !$0.isFloating }
            .sorted { a, b in
                if a.isMinimized != b.isMinimized { return !a.isMinimized }
                return a.title < b.title
            }
            .map { PreviewItem(id: $0.windowId, title: $0.title, isMinimized: $0.isMinimized, image: nil) }
    }

    func show(for app: NSRunningApplication, iconRect: CGRect) {
        cancelDismiss()
        currentAppPID = app.processIdentifier
        currentIconRect = iconRect
        reload(app)
    }

    private func reload(_ app: NSRunningApplication) {
        let generation = model.beginLoad()
        imageQueue.cancelAllOperations()
        let pid = app.processIdentifier
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self else { return }
            let items = self.buildItems(for: app)
            DispatchQueue.main.async {
                guard self.model.generation == generation, self.currentAppPID == pid else { return }
                guard !app.isTerminated, !items.isEmpty, SettingsManager.shared.hoverPreviewEnabled,
                      !SettingsManager.shared.paused else { self.hide(); return }
                self.model.items = items
                self.model.needsPermission = !ScreenCaptureManager.shared.hasPermission()
                self.positionWindow(itemCount: items.count + (self.model.needsPermission ? 1 : 0))
                self.window?.orderFrontRegardless()
                if !self.model.needsPermission { self.loadThumbnails(items: items) }
            }
        }
    }

    func hide() {
        cancelDismiss()
        guard currentAppPID != nil || !model.items.isEmpty else { return }
        currentAppPID = nil
        model.beginLoad()
        imageQueue.cancelAllOperations()
        window?.orderOut(nil)
        model.items = []
        model.needsPermission = false
    }

    func mouseMovedOutside(point: CGPoint) {
        guard currentAppPID != nil, let window else { return }
        guard window.isVisible else { hide(); return }
        // 命中检测：预览条内 → 取消收起；图标内 → 保持；两者之外 → 延时收起
        let akPoint = ScreenLocator.appKitPoint(fromCGGlobal: point)
        if window.frame.contains(akPoint) {
            cancelDismiss()
            return
        }
        let iconAkRect = self.iconAkRect()
        if iconAkRect.insetBy(dx: -6, dy: -6).contains(akPoint) {
            cancelDismiss()
            return
        }
        // 预览保持显示：鼠标仍在 Dock 区域内不收起
        if SettingsManager.shared.previewStaysVisible
            && DockEventMonitor.shared.isInDockRegion(point) {
            cancelDismiss()
            return
        }
        scheduleDismiss()
    }

    func mouseInsideChanged(_ inside: Bool) {
        guard currentAppPID != nil else { return }
        if inside {
            cancelDismiss()
        } else {
            scheduleDismiss()
        }
    }

    func cardClicked(_ windowId: UInt32) {
        guard let pid = currentAppPID,
              let app = NSRunningApplication(processIdentifier: pid) else { return }
        let generation = model.generation
        WindowManager.shared.toggleWindow(windowId: windowId, app: app) { [weak self] in
            guard let self, self.model.generation == generation, self.currentAppPID == pid else { return }
            self.reload(app)
        }
    }

    // MARK: - 私有

    private func scheduleDismiss() {
        guard dismissWork == nil else { return }
        let work = DispatchWorkItem { [weak self] in
            self?.dismissWork = nil
            self?.hide()
        }
        dismissWork = work
        let delay: TimeInterval = SettingsManager.shared.previewStaysVisible ? 1.2 : 0.32
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    private func cancelDismiss() {
        dismissWork?.cancel()
        dismissWork = nil
    }

    private func iconAkRect() -> CGRect {
        // Dock 图标 rect 是 CG 全局坐标（左上原点）→ AppKit 全局坐标（左下原点）
        let bottomLeft = ScreenLocator.appKitPoint(
            fromCGGlobal: CGPoint(x: currentIconRect.minX, y: currentIconRect.maxY)
        )
        return CGRect(
            x: currentIconRect.origin.x,
            y: bottomLeft.y,
            width: currentIconRect.width,
            height: currentIconRect.height
        )
    }

    private func positionWindow(itemCount: Int) {
        guard let window else { return }
        let iconRect = iconAkRect()
        let count = max(itemCount, 1)
        let center = CGPoint(x: currentIconRect.midX, y: currentIconRect.midY)
        let screen = ScreenLocator.screenContainingCG(point: center)
        let width = min(CGFloat(count) * cardWidth + 12, 800, (screen?.visibleFrame.width ?? 816) - 16)
        let height = barHeight

        // 按 Dock 方向定位预览条（底部=上方居中；左右=侧面垂直居中）
        let dockPos = DockPositionManager.shared.position(for: screen)
        var frame: NSRect
        switch dockPos {
        case .bottom:
            frame = NSRect(x: iconRect.midX - width / 2, y: iconRect.maxY + 8,
                           width: width, height: height)
        case .left:
            frame = NSRect(x: iconRect.maxX + 8, y: iconRect.midY - height / 2,
                           width: width, height: height)
        case .right:
            frame = NSRect(x: iconRect.minX - width - 8, y: iconRect.midY - height / 2,
                           width: width, height: height)
        }
        // 防出屏
        if let screen {
            let visible = screen.visibleFrame
            if frame.maxX > visible.maxX { frame.origin.x = visible.maxX - frame.width - 8 }
            if frame.minX < visible.minX { frame.origin.x = visible.minX + 8 }
            if frame.maxY > visible.maxY { frame.origin.y = visible.maxY - frame.height - 8 }
            if frame.minY < visible.minY { frame.origin.y = visible.minY + 8 }
        }
        window.setFrame(frame, display: true)
    }

    private func loadThumbnails(items: [PreviewItem]) {
        let generation = model.generation
        for item in items {
            imageQueue.addOperation { [weak self] in
                let image = ScreenCaptureManager.shared.captureWindow(windowId: item.id)
                DispatchQueue.main.async {
                    self?.model.apply(image: image, to: item.id, generation: generation)
                }
            }
        }
    }
}

struct PreviewBarView: View {
    @ObservedObject var model: PreviewBarModel
    @ObservedObject private var panel = PanelModel.shared

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(model.items) { item in
                    Button { PreviewBarController.shared.cardClicked(item.id) } label: {
                        PreviewCard(item: item)
                    }.buttonStyle(.plain)
                }
                if model.needsPermission {
                    Button { ScreenCaptureManager.shared.openPermissionSettings() } label: {
                        VStack(spacing: 8) {
                            Image(systemName: "rectangle.dashed").font(.title2)
                            Text("启用缩略图").font(PanelInk.title)
                            Text("屏幕录制权限 ↗").font(.caption)
                        }
                        .frame(width: 128, height: 120)
                        .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 10))
                    }.buttonStyle(.plain)
                }
            }.padding(10)
        }
        .frame(height: 140)
        .background(PanelSurface())
        .clipShape(RoundedRectangle(cornerRadius: 15, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 15, style: .continuous).strokeBorder(PanelInk.line))
        .preferredColorScheme(panel.appearance.scheme)
        .onHover { PreviewBarController.shared.mouseInsideChanged($0) }
    }
}

struct PreviewCard: View {
    let item: PreviewItem
    @State private var hover = false
    var body: some View {
        VStack(spacing: 7) {
            ZStack {
                if let image = item.image {
                    Image(nsImage: image).resizable().aspectRatio(contentMode: .fit)
                } else {
                    Image(systemName: "macwindow").font(.title).foregroundStyle(.secondary)
                }
            }
            .frame(width: 128, height: 92)
            .background(Color.primary.opacity(hover ? 0.12 : 0.06))
            .clipShape(RoundedRectangle(cornerRadius: 9))
            .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(hover ? PanelInk.accent : PanelInk.line))
            HStack(spacing: 5) {
                Image(systemName: item.isMinimized ? "minus.circle" : "rectangle")
                    .foregroundStyle(item.isMinimized ? Color.secondary : PanelInk.accent)
                    .accessibilityLabel(item.isMinimized ? "已收起" : "可见")
                Text(item.title.isEmpty ? "窗口" : item.title)
                    .lineLimit(1).truncationMode(.middle)
            }.font(.system(size: 11)).frame(width: 128)
        }
        .frame(height: 120).contentShape(Rectangle())
        .help(item.title).onHover { hover = $0 }
    }
}
