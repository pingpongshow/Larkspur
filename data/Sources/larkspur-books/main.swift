import Foundation
import LarkspurBooks
@_spi(Shell) import LarkspurKit
import LarkspurSystem

Application.isService = true
let app = Application.shared
app.name = "Larkspur Books"
app.staysWithoutWindows = true
let keeper = Keeper(), teller = Teller()
Bus.session.serve(Books.service, Books.path) { call in
    guard call.interface == Books.service, call.member == "Refresh" else { return nil }
    keeper.run()
    return []
}
app.run()
