import SwiftUI

/// The capybara line of the app icon (issue #641), in the icon's 1024-pt grid. Measured from the
/// first app icon: the points sit on the centre of its line. Since #959 the app icons are drawn
/// from these literals by `scripts/app-icon/app_icon.py`, which parses this file: keep its shape
/// (one literal per constant) and run the script after a change. `viewBox` is the square of the
/// grid the mark is shown in.
nonisolated enum CapybaraMarkGeometry {
    /// The square of the 1024 grid the mark fills, centred on the figure.
    static let viewBox = CGRect(x: 150, y: 175, width: 730, height: 730)
    /// The icon's line width in the grid.
    static let lineWidth: CGFloat = 20
    /// The ground line the bars and both feet stand on.
    static let baseline: CGFloat = 863

    /// The open outline in three runs, joined at the two sharp corners where the ear meets the
    /// head. Each run is a smooth curve through its points (Catmull–Rom). It starts at the foot of
    /// the first bar, runs along the ground, up the back, round the ear, over the nose and down the
    /// front leg, and ends at the foot of the third bar.
    static let back: [(CGFloat, CGFloat)] = [
        (305, 863), (290.9, 863.1), (276.8, 862.3), (262.9, 860.3), (249.5, 856), (236.9, 849.6),
        (225.5, 841.5), (215.7, 831.4), (207.3, 820), (200.5, 807.7), (195.5, 794.5),
        (191.8, 780.9), (189, 767.1), (187.4, 753.1), (186.6, 739), (186.7, 724.9), (187.8, 710.9),
        (189.5, 696.9), (191.9, 683), (195.1, 669.3), (198.8, 655.7), (203.4, 642.4),
        (208.4, 629.2), (214.1, 616.3), (220.2, 603.6), (226.9, 591.2), (234, 579), (241.2, 566.9),
        (248.8, 555), (256.4, 543.2), (264.1, 531.3), (271.8, 519.5), (279.2, 507.6),
        (286.4, 495.4), (293.4, 483.2), (300.1, 470.8), (306.6, 458.3), (312.6, 445.5),
        (318.2, 432.6), (323.4, 419.5), (328.4, 406.3), (333.6, 393.2), (338.7, 380.1),
        (344.2, 367.1), (350.2, 354.3), (356.7, 341.8), (363.8, 329.6), (370, 317)
    ]

    static let ear: [(CGFloat, CGFloat)] = [
        (370, 317), (361.1, 305.9), (353.5, 293.8), (348.5, 280.5), (346.7, 266.4), (348.9, 252.4),
        (355.5, 239.7), (365.4, 229.6), (378.2, 223.4), (392.3, 221.6), (406.3, 224.1),
        (419.1, 230.3), (429.8, 239.6), (438.6, 250.9), (446, 263)
    ]

    static let head: [(CGFloat, CGFloat)] = [
        (446, 263), (459.9, 265.1), (473.9, 263.5), (487.9, 262.3), (502, 261.6), (516.1, 261.7),
        (530.1, 262.4), (544.2, 263.5), (558.2, 264.9), (572.2, 266.8), (586, 269.2),
        (599.9, 271.8), (613.6, 274.9), (627.2, 278.6), (640.8, 282.4), (654.3, 286.5),
        (667.7, 290.8), (681, 295.5), (694.2, 300.3), (707.3, 305.4), (720.4, 310.6),
        (733.3, 316.3), (746.1, 322.3), (758.8, 328.3), (771.3, 334.7), (783.6, 341.7),
        (795.5, 349.2), (806.4, 358.1), (815.8, 368.6), (823.2, 380.6), (828.7, 393.5),
        (832.2, 407.2), (833.8, 421.1), (834, 435.2), (833, 449.3), (831.1, 463.2), (828.5, 477.1),
        (825.2, 490.8), (821, 504.2), (816, 517.4), (809.8, 530), (801.8, 541.6), (792, 551.7),
        (780.5, 559.7), (767.6, 565.5), (754.1, 569.3), (740.3, 572.1), (726.5, 575.1),
        (713.4, 580.2), (702, 588.4), (693.8, 599.7), (689, 613), (687.4, 626.9), (688.3, 641),
        (690.7, 654.8), (693.9, 668.6), (697.4, 682.2), (700.9, 695.9), (704.2, 709.6),
        (707.4, 723.3), (710.5, 737), (713.2, 750.9), (715.2, 764.8), (716.9, 778.8),
        (717.6, 792.8), (716.8, 806.9), (714.2, 820.7), (709, 833.8), (700.9, 845.3), (690, 854.1),
        (677.1, 859.7), (663.3, 862.5), (649.3, 863.1), (635.2, 863.1), (621.1, 863.1), (607, 863)
    ]

    /// The closed eye, a quadratic curve from `eyeStart` to `eyeEnd`.
    static let eyeStart = CGPoint(x: 522, y: 360)
    static let eyeControl = CGPoint(x: 559.5, y: 382)
    static let eyeEnd = CGPoint(x: 597, y: 364.5)

    /// The nose, a filled ellipse turned by `noseDegrees` about its centre.
    static let noseCenter = CGPoint(x: 781.8, y: 407.2)
    static let noseRadii = CGSize(width: 22, height: 15.4)
    static let noseDegrees: Double = 47

    /// One bar: left and right edge (line centres) and its top at full height.
    struct Bar {
        let left: CGFloat
        let right: CGFloat
        let top: CGFloat
    }

    static let bars = [
        Bar(left: 305, right: 376.5, top: 701.6),
        Bar(left: 419, right: 488, top: 619.5),
        Bar(left: 530.5, right: 607, top: 521.5)
    ]
    /// The radius of a bar's two top corners at full height.
    static let barCornerRadius: CGFloat = 28
}
