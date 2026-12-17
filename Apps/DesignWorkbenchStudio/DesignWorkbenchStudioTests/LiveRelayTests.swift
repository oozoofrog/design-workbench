#if os(macOS) || os(iOS)
import CryptoKit
import Foundation
import Testing
@testable import DesignWorkbenchStudio

struct LiveRelayTests {
    private let ticket = String(repeating: "0123456789abcdef", count: 4)

    @Test func onlyCanonicalTailnetIPv4InvitationsAreAccepted() throws {
        for host in ["100.64.0.0", "100.99.1.250", "100.127.255.255"] {
            let url = try #require(URL(string: "design-workbench://cydeck-live/\(host)/\(ticket)"))
            let offer = try #require(LiveRelayOffer(url: url))
            #expect(offer.host == host && offer.ticket == ticket)
        }
        for host in [
            "100.63.255.255", "100.128.0.0", "100.100.100.100", "127.0.0.1", "192.168.1.1", "::1", "localhost",
            "100.64.256.0", "100.064.1.2", "100.64.+1.2", "100.64.0", "100.64.1.2.", "100.64..2", "100.64.1.1:4751"
        ] {
            #expect(LiveRelayOffer(host: host, ticket: ticket) == nil)
        }
        for invalid in [ticket.uppercased(), String(ticket.dropLast()), ticket + "0", String(repeating: "g", count: 64)] {
            #expect(LiveRelayOffer(host: "100.64.1.2", ticket: invalid) == nil)
        }
    }

    @Test func alternateRoutesAndExtraFieldsAreRejected() throws {
        let path = "/100.66.7.8/\(ticket)"
        let base = "design-workbench://cydeck-live"
        for string in [
            "http://cydeck-live" + path, "design-workbench://other" + path, "design-workbench://user@cydeck-live" + path,
            base + ":4751" + path, base + path + "#secret", base + path + "?port=1", base + path + "/",
            base + "/" + path, base + "/100.66.7.%38/\(ticket)", base + path + "/extra"
        ] {
            let url = try #require(URL(string: string))
            #expect(LiveRelayOffer(url: url) == nil)
        }
    }

    @Test func endpointsAgreeAndOnlyTheIntendedExchangeCanOpenTheInvitation() throws {
        let mac = Curve25519.KeyAgreement.PrivateKey()
        let phone = Curve25519.KeyAgreement.PrivateKey()
        let macPublic = mac.publicKey.rawRepresentation
        let phonePublic = phone.publicKey.rawRepresentation
        let server = try LiveRelayHandshake(ticket: ticket, local: mac, peer: phonePublic, server: true)
        let client = try LiveRelayHandshake(ticket: ticket, local: phone, peer: macPublic, server: false)
        #expect(server.code == client.code && server.code.count == 6 && server.code.allSatisfy(\.isNumber))
        #expect(server.digest == client.digest && server.digest.count == 64)
        #expect(server.peer == client.peer)
        let key = Data(repeating: 0xa5, count: 32).base64EncodedString()
        let sealed = try server.seal(key)
        #expect(sealed.count == 60)
        #expect(try client.unseal(sealed) == key)
        let otherTicket = String(repeating: "b", count: 64)
        let other = try LiveRelayHandshake(ticket: otherTicket, local: phone, peer: macPublic, server: false)
        #expect(other.digest != server.digest)
        #expect(throws: (any Error).self) { try other.unseal(sealed) }
        let commitment = LiveRelayHandshake.commitment(phonePublic, ticket: ticket)
        #expect(commitment != LiveRelayHandshake.commitment(phonePublic, ticket: otherTicket))
        #expect(commitment != LiveRelayHandshake.commitment(macPublic, ticket: ticket))
        for index in [0, 15, 59] {
            var tampered = sealed
            tampered[index] ^= 1
            #expect(throws: (any Error).self) { try client.unseal(tampered) }
        }
        #expect(throws: (any Error).self) { try client.unseal(sealed.dropLast()) }
        #expect(throws: (any Error).self) { try server.seal(Data(repeating: 0, count: 31).base64EncodedString()) }
    }
}
#endif
