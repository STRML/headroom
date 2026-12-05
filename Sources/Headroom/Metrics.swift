import AppKit

enum Metrics {
    static let panelWidth: CGFloat = 472
    static let headerHeight: CGFloat = 82
    static let footerHeight: CGFloat = 34
    static let separatorHeight: CGFloat = 1
    static let columnHeaderHeight: CGFloat = 24
    static let rowHeight: CGFloat = 36
    static let rowSpacing: CGFloat = 2
    static let groupDividerHeight: CGFloat = 9
    static let bodyVerticalPadding: CGFloat = 6
    static let minContentHeight: CGFloat = 140
    static let maxHeightFraction: CGFloat = 0.72
    static let statusItemGap: CGFloat = 4
    static let screenMargin: CGFloat = 8
    static let cornerRadius: CGFloat = 12
    static let settingsMinHeight: CGFloat = 286

    static var chromeHeight: CGFloat {
        headerHeight + footerHeight + 2 * separatorHeight
    }

    static func contentHeight(seatCount: Int, groupCount: Int, showingSettings: Bool) -> CGFloat {
        let rows = max(1, seatCount)
        let dividers = max(0, groupCount - 1)
        let matrix = columnHeaderHeight
            + 2 * bodyVerticalPadding
            + CGFloat(rows) * rowHeight
            + CGFloat(max(0, rows - 1)) * rowSpacing
            + CGFloat(dividers) * groupDividerHeight
        let target = showingSettings ? max(matrix, settingsMinHeight) : matrix
        return max(minContentHeight, target)
    }

    static func panelHeight(seatCount: Int, groupCount: Int, showingSettings: Bool, maxHeight: CGFloat) -> CGFloat {
        let maxContent = max(minContentHeight, maxHeight - chromeHeight)
        let content = min(contentHeight(seatCount: seatCount, groupCount: groupCount, showingSettings: showingSettings), maxContent)
        return chromeHeight + content
    }
}
