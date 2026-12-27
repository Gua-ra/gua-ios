//
// Copyright 2026 Gua
//
// SPDX-License-Identifier: AGPL-3.0-only
// Please see LICENSE files in the repository root for full details.
//

@testable import ElementX
import Foundation
import Testing

struct ServiceCardGateTests {
    private let approval = ServiceCardFixtures.shared.approval
    private let eventJSON = ServiceCardFixtures.eventJSON(ServiceCardFixtures.content("places"))
    
    @Test
    func sharedHashes() {
        #expect(ServiceCardApprovedList.hash(senderID: approval.sender, service: approval.service, roomID: approval.room) == approval.entry)
        #expect(ServiceCardApprovedList.hash(senderID: approval.sender, service: approval.service, roomID: "*") == approval.entryAnyRoom)
    }
    
    @Test
    func anApprovedCard() throws {
        let approved = try #require(message(gate()))
        #expect(approved.source == ServiceCardSource(senderID: approval.sender, service: approval.service, roomID: approval.room))
        #expect(approved.card.ref == "pottery")
    }
    
    @Test
    func anyRoomApprovesEveryRoom() {
        #expect(message(gate(list: approval.entryAnyRoom, roomID: "!other:example.org")) != nil)
        #expect(message(gate(roomID: "!other:example.org")) == nil)
    }
    
    @Test
    func anApprovalIsForOneSender() {
        #expect(message(gate(), senderID: "@other:example.org") == nil)
        #expect(message(gate(list: approval.entryAnyRoom), senderID: "@other:example.org") == nil)
    }
    
    @Test(arguments: [nil, "", " ", ",", "*", "abc"])
    func aListWithoutHashesIsEmpty(list: String?) {
        #expect(ServiceCardApprovedList(list).isEmpty)
        #expect(message(gate(list: list)) == nil)
    }
    
    @Test
    func readingTheList() {
        let entry = approval.entry
        #expect(message(gate(list: " \(entry)\n, \(String(repeating: "0", count: 64))")) != nil)
        #expect(ServiceCardApprovedList(entry.uppercased()).isEmpty, "Only the lower-case form is an entry.")
        #expect(ServiceCardApprovedList(entry + entry).isEmpty)
    }
    
    @Test
    func thisBuildApprovesNothing() {
        #expect(GuaDeployment.current.serviceCardApprovals.isEmpty)
    }
    
    @Test
    func anUnencryptedRoomHasNoCards() {
        #expect(message(gate(isRoomEncrypted: false)) == nil)
    }
    
    @Test
    func ownMessagesHaveNoCards() {
        #expect(message(gate(), isOutgoing: true) == nil)
        #expect(message(gate(ownUserID: approval.sender)) == nil, "The account of the service is no exception.")
    }
    
    @Test
    func aLocalEchoHasNoCard() {
        #expect(gate().message(senderID: approval.sender, isOutgoing: false, authenticity: nil, eventJSON: nil) == nil)
    }
    
    @Test
    func authenticity() {
        let accepted: [EncryptionAuthenticity?] = [nil, .unverifiedIdentity(color: .gray), .notGuaranteed(color: .gray)]
        for authenticity in accepted {
            #expect(message(gate(), authenticity: authenticity) != nil, "\(String(describing: authenticity))")
        }
        let refused: [EncryptionAuthenticity] = [.unsignedDevice(color: .red), .unknownDevice(color: .red), .verificationViolation(color: .red),
                                                 .mismatchedSender(color: .red), .sentInClear(color: .red)]
        for authenticity in refused {
            #expect(message(gate(), authenticity: authenticity) == nil, "\(authenticity)")
        }
    }
    
    @Test
    func theEventIsNotReadWithoutApprovals() {
        var reads = 0
        func json() -> String? {
            reads += 1
            return eventJSON
        }
        #expect(gate(list: nil).message(senderID: approval.sender, isOutgoing: false, authenticity: nil, eventJSON: json()) == nil)
        #expect(reads == 0)
    }
    
    // MARK: - Private
    
    // MARK: - Language
    
    @Test(arguments: [("pt-BR", "pt-BR"), ("en", "en"), ("es", "es"), ("fr", "fr")])
    func anApprovalNamesTheLanguageOfItsCards(suffix: String, language: String) throws {
        let approved = try #require(message(gate(list: "\(approval.entry):\(suffix)")))
        #expect(approved.locale?.language == language)
    }
    
    /// A connection is never lost because of the language: the card is still approved, in the app language.
    @Test(arguments: ["de", "pt", "pt-PT", "", "pt-BR:fr", "x"])
    func anUnshippedLanguageStillApproves(suffix: String) throws {
        let approved = try #require(message(gate(list: "\(approval.entry):\(suffix)")))
        #expect(approved.locale == nil)
    }
    
    @Test
    func withoutALanguageTheAppLanguageApplies() throws {
        #expect(try #require(message(gate())).locale == nil)
    }
    
    @Test
    func theEntryOfTheRoomWinsOverTheOneOfEveryRoom() throws {
        let list = "\(approval.entryAnyRoom):fr, \(approval.entry):pt-BR"
        #expect(try #require(message(gate(list: list))).locale?.language == "pt-BR")
        #expect(try #require(message(gate(list: list, roomID: "!other:example.org"))).locale?.language == "fr")
        #expect(try #require(message(gate(list: "\(approval.entryAnyRoom):fr, \(approval.entry)"))).locale?.language == "fr")
    }
    
    @Test
    func aLanguageApprovesNothingWithoutAHash() {
        #expect(ServiceCardApprovedList("pt-BR").isEmpty)
        #expect(ServiceCardApprovedList(":pt-BR").isEmpty)
        #expect(ServiceCardApprovedList("\(approval.entry.uppercased()):pt-BR").isEmpty)
    }
    
    @Test
    func theMessageKeepsTheSendersName() throws {
        let approved = try #require(gate().message(senderID: approval.sender, senderDisplayName: "Craft", isOutgoing: false, authenticity: nil, eventJSON: eventJSON))
        #expect(approved.senderDisplayName == "Craft")
        #expect(approved.with(ref: "glazing").senderDisplayName == "Craft")
    }
    
    @Test(arguments: [("en", "en"), ("en-GB", "en"), ("en_US", "en"), ("es-MX", "es"), ("fr-CA", "fr"), ("pt-BR", "pt-BR"), ("pt_BR", "pt-BR"), ("PT-br", "pt-BR")])
    func shippedLanguages(tag: String, language: String) {
        #expect(ServiceLocale(tag)?.language == language)
    }
    
    @Test(arguments: ["pt", "pt-PT", "de", "", "-", "zh-Hans"])
    func languagesThisAppDoesNotShip(tag: String) {
        #expect(ServiceLocale(tag) == nil)
    }
    
    private func gate(list: String? = ServiceCardFixtures.shared.approval.entry,
                      ownUserID: String = "@me:example.org",
                      roomID: String = ServiceCardFixtures.shared.approval.room,
                      isRoomEncrypted: Bool = true) -> ServiceCardGate {
        ServiceCardGate(approvals: ServiceCardApprovedList(list), ownUserID: ownUserID, roomID: roomID, isRoomEncrypted: isRoomEncrypted)
    }
    
    private func message(_ gate: ServiceCardGate,
                         senderID: String = ServiceCardFixtures.shared.approval.sender,
                         isOutgoing: Bool = false,
                         authenticity: EncryptionAuthenticity? = nil) -> ServiceCardMessage? {
        gate.message(senderID: senderID, isOutgoing: isOutgoing, authenticity: authenticity, eventJSON: eventJSON)
    }
}
