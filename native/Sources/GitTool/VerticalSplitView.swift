// Copyright (c) 2026 zhiyu
// SPDX-License-Identifier: LicenseRef-Sprig-NC-SA-1.0

import AppKit
import SwiftUI

enum VerticalSplitLayout {
    case commit, history

    var defaultHeight: CGFloat { self == .commit ? 320 : 160 }
    var minimumTopHeight: CGFloat { self == .commit ? 200 : 100 }
    var minimumBottomHeight: CGFloat { self == .commit ? 260 : 210 }
    var preferenceKey: String { self == .commit ? "Sprig.commitPanelHeight" : "Sprig.historyMessageHeight" }
}

struct VerticalSplitView<Top: View, Bottom: View>: NSViewRepresentable {
    let layout: VerticalSplitLayout
    let top: Top
    let bottom: Bottom

    init(layout: VerticalSplitLayout, @ViewBuilder top: () -> Top, @ViewBuilder bottom: () -> Bottom) {
        self.layout = layout; self.top = top(); self.bottom = bottom()
    }
    func sizeThatFits(_ proposal: ProposedViewSize, nsView: VerticalWorkspaceSplitView<Top, Bottom>, context: Context) -> CGSize? {
        CGSize(width: proposal.width ?? 340, height: proposal.height ?? 560)
    }
    func makeNSView(context: Context) -> VerticalWorkspaceSplitView<Top, Bottom> {
        VerticalWorkspaceSplitView(top: top, bottom: bottom, layout: layout)
    }
    func updateNSView(_ view: VerticalWorkspaceSplitView<Top, Bottom>, context: Context) {
        view.top.rootView = top; view.bottom.rootView = bottom
    }
}

final class VerticalWorkspaceSplitView<Top: View, Bottom: View>: NSSplitView, NSSplitViewDelegate {
    let top: NSHostingView<Top>
    let bottom: NSHostingView<Bottom>
    private let layout: VerticalSplitLayout
    private let preferences: UserDefaults
    private var preferredHeight: CGFloat
    private var layingOut = false
    private var resizingFrame = false

    init(top: Top, bottom: Bottom, layout: VerticalSplitLayout, preferences: UserDefaults = .standard) {
        self.top = NSHostingView(rootView: top)
        self.bottom = NSHostingView(rootView: bottom)
        self.layout = layout
        self.preferences = preferences
        let saved = preferences.double(forKey: layout.preferenceKey)
        let minimum = layout == .commit ? layout.minimumBottomHeight : layout.minimumTopHeight
        preferredHeight = saved.isFinite && saved >= minimum ? saved : layout.defaultHeight
        super.init(frame: .zero)
        self.top.sizingOptions = []; self.bottom.sizingOptions = []
        isVertical = false; dividerStyle = .thin; delegate = self
        addSubview(self.top); addSubview(self.bottom)
        setAccessibilityLabel(layout == .commit ? "上下拖动调整文件列表与提交区域高度，双击恢复默认" : "上下拖动调整提交说明与差异区域高度，双击恢复默认")
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }
    override var isFlipped: Bool { true }
    override var dividerColor: NSColor { NSColor.white.withAlphaComponent(0.10) }

    private var usableHeight: CGFloat { max(0, bounds.height - dividerThickness) }
    private var minimumTopHeight: CGFloat { min(layout.minimumTopHeight, maximumTopHeight) }
    private var maximumTopHeight: CGFloat { max(0, usableHeight - layout.minimumBottomHeight) }

    override func setFrameSize(_ newSize: NSSize) {
        // AppKit posts a resize notification after resizeSubviews has returned too.
        // Temporary window constraints must not overwrite the user's chosen height.
        let wasResizing = resizingFrame
        resizingFrame = true
        super.setFrameSize(newSize)
        resizingFrame = wasResizing
    }
    override func resizeSubviews(withOldSize oldSize: NSSize) {
        guard !layingOut else { return }
        layingOut = true; defer { layingOut = false }
        super.resizeSubviews(withOldSize: oldSize)
        positionDivider()
    }
    private func positionDivider() {
        guard bounds.height > 0 else { return }
        let topHeight = layout == .commit ? usableHeight - preferredHeight : preferredHeight
        setPosition(min(max(minimumTopHeight, topHeight), maximumTopHeight), ofDividerAt: 0)
    }
    func resetHeight() {
        preferredHeight = layout.defaultHeight
        layingOut = true; positionDivider(); layingOut = false
        preferences.set(preferredHeight, forKey: layout.preferenceKey)
    }
    func splitView(_ splitView: NSSplitView, constrainMinCoordinate proposedMinimumPosition: CGFloat, ofSubviewAt dividerIndex: Int) -> CGFloat { minimumTopHeight }
    func splitView(_ splitView: NSSplitView, constrainMaxCoordinate proposedMaximumPosition: CGFloat, ofSubviewAt dividerIndex: Int) -> CGFloat { maximumTopHeight }
    func splitView(_ splitView: NSSplitView, canCollapseSubview subview: NSView) -> Bool { false }
    func splitView(_ splitView: NSSplitView, effectiveRect proposedEffectiveRect: NSRect, forDrawnRect drawnRect: NSRect, ofDividerAt dividerIndex: Int) -> NSRect {
        proposedEffectiveRect.insetBy(dx: 0, dy: -4)
    }
    func splitViewDidResizeSubviews(_ notification: Notification) {
        guard !layingOut, !resizingFrame, usableHeight >= layout.minimumTopHeight + layout.minimumBottomHeight else { return }
        preferredHeight = layout == .commit ? bottom.frame.height : top.frame.height
        preferences.set(preferredHeight, forKey: layout.preferenceKey)
    }
    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        if event.clickCount == 2, abs(point.y - top.frame.maxY) < 7 {
            resetHeight()
        } else { super.mouseDown(with: event) }
    }
}
