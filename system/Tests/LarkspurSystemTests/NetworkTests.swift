import Foundation
import Testing
@testable import LarkspurSystem

@Suite struct NetworkTests {
    @Test func readsAddresses() {
        #expect(Network.isIPv4("192.168.1.20") && !Network.isIPv4("192.168.1.256") && !Network.isIPv4("1.2.3") && !Network.isIPv4("01.2.3.4") && !Network.isIPv4("1.2.3.4 "))
        #expect(Network.isAddress("2620:fe::fe") && Network.isAddress("::1") && !Network.isAddress("2620:fe::fe::1") && !Network.isAddress("example.com"))
        #expect(Network.number(v4: "9.9.9.9") == 151587081 && Network.number(v4: "192.168.1.1") == 0x0101A8C0)
        #expect(Network.prefix("255.255.255.0") == 24 && Network.prefix("/25") == 25 && Network.prefix("16") == 16 && Network.prefix("255.255.255.255") == 32 && Network.prefix("128.0.0.0") == 1)
        #expect(Network.prefix("255.0.255.0") == nil && Network.prefix("33") == nil && Network.prefix("") == nil)
        #expect(Network.mask(24) == "255.255.255.0" && Network.mask(25) == "255.255.255.128" && Network.mask(32) == "255.255.255.255" && Network.mask(0) == "0.0.0.0")
        #expect(Network.text(v6: Network.bytes(v6: "2620:00fe:0:0::fe")!) == "2620:fe::fe")
    }
    @Test func changesOnlyTheAddresses() {
        func group(_ name: String, _ values: [(String, BusValue)]) -> BusValue { .entry(.string(name), .array("{sv}", values.map { .entry(.string($0.0), .variant($0.1)) })) }
        let old = [group("connection", [("id", .string("Wired")), ("uuid", .string("5e1f"))]),
                   group("ipv4", [("method", .string("auto")), ("addresses", .array("au", [])), ("dns-search", .array("s", [.string("home")]))]),
                   group("802-3-ethernet", [("mtu", .uint32(1500))])]
        var a = Network.Addresses()
        (a.isManual, a.address, a.mask, a.router, a.names) = (true, "10.0.0.5", "255.255.255.0", "10.0.0.1", ["1.1.1.1", "2606:4700:4700::1111"])
        let new = BusValue.array("{sa{sv}}", Network.change(old, to: a)).dictionary
        let four = new["ipv4"]!.dictionary, six = new["ipv6"]!.dictionary
        #expect(new["connection"]!.dictionary["uuid"]?.string == "5e1f" && new["802-3-ethernet"]!.dictionary["mtu"]?.int == 1500)
        #expect(four["addresses"] == nil && four["dns-search"]?.items.first?.string == "home" && four["method"]?.string == "manual" && four["gateway"]?.string == "10.0.0.1")
        #expect(four["address-data"]?.items.first?.dictionary["prefix"]?.int == 24 && four["ignore-auto-dns"]?.bool == true)
        #expect(six["dns"]?.items.count == 1 && six["method"]?.string == "auto")
        let back = Network.addresses(ipv4: four, ipv6: six)
        #expect(back == a)
        a.isManual = false; a.names = []
        let auto = BusValue.array("{sa{sv}}", Network.change(Network.change(old, to: a), to: a)).dictionary["ipv4"]!.dictionary
        #expect(auto["method"]?.string == "auto" && auto["address-data"] == nil && auto["gateway"] == nil && auto["ignore-auto-dns"]?.bool == false)
    }
    @Test func signsIn() {
        var s = Network.SignIn()
        #expect(s.problem == "A user name is needed.")
        s.name = " sam "; s.password = "x"
        #expect(s.problem?.contains("pose as it") == true)
        s.domain = "example.edu"
        #expect(s.problem == nil)
        let values = Dictionary(uniqueKeysWithValues: s.settings)
        #expect(values["identity"]?.string == "sam" && values["system-ca-certs"]?.bool == true && values["phase2-auth"]?.string == "mschapv2" && values["ca-cert"] == nil)
        s.method = .tls; s.authority = "/home/sam/ca.pem"; s.domain = ""
        #expect(s.problem == "Your certificate is needed.")
        s.certificate = "/home/sam/me.p12"
        let tls = Dictionary(uniqueKeysWithValues: s.settings)
        #expect(s.problem == nil && tls["password"] == nil && tls["eap"]?.items.first?.string == "tls")
        #expect(tls["ca-cert"]?.data == Data("file:///home/sam/ca.pem".utf8) + [0] && tls["private-key"]?.data == Data("file:///home/sam/me.p12".utf8) + [0])
    }
}
