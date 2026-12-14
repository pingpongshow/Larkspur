import Foundation
import InstallWork
import SnapshotWork

// The same work in folders that a test names. It is not part of the system.
let given = (try? JSONSerialization.jsonObject(with: Data((ProcessInfo.processInfo.environment["PLACES"] ?? "").utf8))) as? [String: String] ?? [:]
var places = Keeper.Places()
guard given.count == 6 else { exit(2) }
(places.home, places.here, places.disk, places.state, places.settings, places.key) = (given["home"]!, given["here"]!, given["disk"]!, given["state"]!, given["settings"]!, given["key"]!)
do { try Keeper(places).answer(try JSONDecoder().decode(SnapshotRequest.self, from: FileHandle.standardInput.readDataToEndOfFile())) } catch { print((error as? Trouble)?.message ?? "\(error)"); exit(1) }
