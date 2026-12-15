import Testing
@testable import Browser

@Suite struct ProtectionTests {
    @Test func knowsItsServices() {
        for yes in ["https://www.netflix.com/watch/1", "https://netflix.com", "https://play.hbomax.com/x", "https://open.spotify.com/track/1", "https://WWW.NETFLIX.com/"] { #expect(Protection.isService(yes), "\(yes)") }
        // Neither look-alikes, nor sites that only share a name with one, nor plain connections.
        for no in ["https://notnetflix.com", "https://netflix.com.example.org", "https://www.example.com", "https://www.youtube.com", "http://netflix.com", "about:blank", ""] { #expect(!Protection.isService(no), "\(no)") }
    }
    @Test func knowsWhoCanPlay() {
        #expect(Protection.mayPlay("com.google.Chrome") && Protection.mayPlay("google-chrome") && Protection.mayPlay(Protection.proposed.id))
        #expect(!Protection.mayPlay("org.gnome.Epiphany"))
    }
}
