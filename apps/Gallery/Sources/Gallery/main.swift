import Foundation
import LarkspurKit

/// Shows what LarkspurKit offers. The automated tests use it too, so it prints
/// what happens.
setvbuf(stdout, nil, _IOLBF, 0)
let page = ProcessInfo.processInfo.environment["GALLERY"] ?? "windows"
switch page {
case "scrolling": showScrolling()
case "text": showText()
case "controls": showControls()
case "browser": showBrowser()
case "menus": showMenus()
default: showWindows()
}
Application.shared.run()
FrameStats.report()
