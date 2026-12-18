import CoreServices
import Foundation
import Testing

@testable import SafariMCPCore

@Suite("Apple events")
struct AppleEventTests {

    @Test("A four-character code reads back as the text it was made from")
    func codes() {
        #expect(Code("bTab").description == "bTab")
        #expect(Code("cha ").raw == 0x6368_6120)
    }

    @Test("A specifier is encoded as an object specifier and decoded to the same specifier")
    func specifierRoundTrip() {
        let tab = SafariTerms.tab(3, inWindow: 7).property(SafariTerms.Properties.tabURL.code)
        let descriptor = Descriptors.descriptor(for: tab)
        #expect(descriptor.descriptorType == DescType(typeObjectSpecifier))
        #expect(Descriptors.value(of: descriptor) == .specifier(tab))
    }

    @Test("Every element of a class, a name and a property of all of them survive the round trip")
    func otherSelectors() {
        let all = SafariTerms.tabs(inWindow: 7).property(SafariTerms.Properties.tabName.code)
        let named = Specifier.element(SafariTerms.window, .name("Invented"), .application)
        for specifier in [all, named] {
            #expect(Descriptors.value(of: Descriptors.descriptor(for: specifier)) == .specifier(specifier))
        }
    }

    @Test("A window is addressed by its unique identifier")
    func identifierForm() throws {
        let descriptor = Descriptors.descriptor(for: SafariTerms.window(1234))
        #expect(descriptor.forKeyword(AEKeyword(keyAEKeyForm))?.enumCodeValue == UInt32(formUniqueID))
        #expect(descriptor.forKeyword(AEKeyword(keyAEKeyData))?.int32Value == 1234)
    }

    @Test("An object specifier of a form this server does not build is an unreadable value, not a guess")
    func unsupportedForm() {
        let record = NSAppleEventDescriptor.record()
        record.setDescriptor(NSAppleEventDescriptor(typeCode: SafariTerms.tab.raw), forKeyword: OSType(keyAEDesiredClass))
        record.setDescriptor(NSAppleEventDescriptor.null(), forKeyword: OSType(keyAEContainer))
        record.setDescriptor(NSAppleEventDescriptor(enumCode: UInt32(formWhose)), forKeyword: OSType(keyAEKeyForm))
        record.setDescriptor(NSAppleEventDescriptor(int32: 1), forKeyword: OSType(keyAEKeyData))
        guard let specifier = record.coerce(toDescriptorType: DescType(typeObjectSpecifier)) else {
            Issue.record("no object specifier")
            return
        }
        guard case .data(let code, _) = Descriptors.value(of: specifier) else {
            Issue.record("a specifier of an unknown form was read as something else")
            return
        }
        #expect(code == Code("obj "))
    }

    @Test("The subject travels as the event's subject attribute, the application included")
    func subject() {
        let target = NSAppleEventDescriptor(bundleIdentifier: "com.example.absent")
        let event = Descriptors.event(for: ScriptEvent("core", "crel", subject: .application), target: target)
        #expect(event.attributeDescriptor(forKeyword: Code("subj").raw)?.descriptorType == DescType(typeNull))
        let plain = Descriptors.event(for: ScriptEvent("core", "getd"), target: target)
        #expect(plain.attributeDescriptor(forKeyword: Code("subj").raw) == nil)
    }

    @Test("Values round-trip through descriptors, a boolean stays a boolean and an enumeration stays an enumeration", arguments: [
        EventValue.boolean(true), .boolean(false), .integer(42), .integer(-7), .integer(5_000_000_000), .real(1.5),
        .text("Äh ü «ñ»"), .type("bTab"), .enumerated("lwdt"), .list([.integer(1), .text("x")]),
        .record([RecordField("pnam", .text("n"))]), .data("TIFF", Data([0x49, 0x49, 0x2A, 0x00])),
    ])
    func values(_ value: EventValue) {
        #expect(Descriptors.value(of: Descriptors.descriptor(for: value)) == value)
    }

    @Test("Text in every type a reply may use reads as the same text")
    func textTypes() throws {
        let sample = "Tide « ñ » 潮"
        let utf16 = Data([0xFE, 0xFF]) + Data(sample.utf16.flatMap { [UInt8($0 >> 8), UInt8($0 & 0xFF)] })
        let littleEndian = Data([0xFF, 0xFE]) + Data(sample.utf16.flatMap { [UInt8($0 & 0xFF), UInt8($0 >> 8)] })
        let replies: [(OSType, Data)] = [
            (OSType(typeUTF8Text), Data(sample.utf8)), (OSType(typeUTF16ExternalRepresentation), utf16),
            (OSType(typeUTF16ExternalRepresentation), littleEndian),
            (OSType(typeUnicodeText), Data(sample.utf16.flatMap { [UInt8($0 & 0xFF), UInt8($0 >> 8)] })),
        ]
        for (type, bytes) in replies {
            let descriptor = try #require(NSAppleEventDescriptor(descriptorType: DescType(type), data: bytes))
            #expect(Descriptors.value(of: descriptor) == .text(sample), "\(Code(raw: type))")
        }
        let plain = try #require(NSAppleEventDescriptor(descriptorType: DescType(typeChar), data: Data("Plain".utf8)))
        #expect(Descriptors.value(of: plain) == .text("Plain"))
    }

    @Test("A version resource reads as its short version string")
    func versionResource() throws {
        var resource = Data(repeating: 0, count: 6)
        resource.append(UInt8(4))
        resource.append(Data("27.0".utf8))
        resource.append(Data([0, 0]))
        let descriptor = try #require(NSAppleEventDescriptor(descriptorType: DescType(typeVersion), data: resource))
        #expect(Descriptors.value(of: descriptor) == .text("27.0"))
    }

    @Test("A 64-bit integer keeps all its bits")
    func wideIntegers() {
        var signed: Int64 = 480_000_000_000
        let descriptor = NSAppleEventDescriptor(descriptorType: DescType(typeSInt64), bytes: &signed, length: 8)
        #expect(descriptor.map(Descriptors.value(of:)) == .integer(480_000_000_000))
        var unsigned: UInt64 = 7
        let small = NSAppleEventDescriptor(descriptorType: DescType(typeUInt64), bytes: &unsigned, length: 8)
        #expect(small.map(Descriptors.value(of:)) == .integer(7))
    }

    @Test("The true and false types read as booleans")
    func booleanTypes() {
        for (type, expected) in [(typeTrue, true), (typeFalse, false)] {
            let descriptor = NSAppleEventDescriptor(descriptorType: DescType(type), data: nil)
            #expect(descriptor.map(Descriptors.value(of:)) == .boolean(expected))
        }
    }

    @Test("A rectangle reads as left, top, right and bottom")
    func rectangle() throws {
        let words: [Int16] = [20, 10, 620, 810]
        let bytes = Data(words.flatMap { [UInt8($0 & 0xFF), UInt8(($0 >> 8) & 0xFF)] })
        let descriptor = try #require(NSAppleEventDescriptor(descriptorType: DescType(typeQDRectangle), data: bytes))
        #expect(Descriptors.value(of: descriptor) == .list([.integer(10), .integer(20), .integer(810), .integer(620)]))
    }

    @Test("A type this server does not know is returned with its code and length, never guessed")
    func unknownType() throws {
        let descriptor = try #require(NSAppleEventDescriptor(descriptorType: DescType(Code("XXXX").raw), data: Data([1, 2, 3])))
        #expect(Descriptors.value(of: descriptor) == .data("XXXX", Data([1, 2, 3])))
        #expect(EventValue.data("XXXX", Data([1, 2, 3])).typeName == "3 bytes of type 'XXXX'")
    }

    @Test("A missing value is encoded as the missing-value type and decoded back")
    func missing() {
        #expect(Descriptors.value(of: Descriptors.descriptor(for: .missing)) == .missing)
    }

    @Test("A list that holds missing values keeps them in place")
    func missingInsideList() {
        let list = EventValue.list([.integer(1), .missing, .text("a"), .missing, .real(4.5)])
        #expect(Descriptors.value(of: Descriptors.descriptor(for: list)) == list)
    }

    @Test("A date carries the moment it was made from")
    func dateDescriptor() {
        let moment = Date(timeIntervalSince1970: 1_800_000_000)
        let descriptor = Descriptors.descriptor(for: .date(moment))
        #expect(descriptor.descriptorType == DescType(typeLongDateTime))
        #expect(Descriptors.value(of: descriptor) == .date(moment))
    }

    @Test("A complete event holds its class, id, target, direct object and parameters")
    func event() {
        let event = SafariTerms.Commands.searchTheWeb.event([
            ("for", .text("tides")), ("in", .specifier(SafariTerms.tab(2, inWindow: 7))),
        ])
        let descriptor = Descriptors.event(for: event, target: NSAppleEventDescriptor(bundleIdentifier: "com.apple.Safari"))
        #expect(descriptor.eventClass == Code("sfri").raw)
        #expect(descriptor.eventID == Code("srch").raw)
        #expect(descriptor.paramDescriptor(forKeyword: Code("qury").raw)?.stringValue == "tides")
        #expect(descriptor.paramDescriptor(forKeyword: Code("dcnm").raw)?.descriptorType == DescType(typeObjectSpecifier))
    }

    @Test("An insertion location carries its position and its object")
    func insertion() {
        let value = EventValue.insertion(position: SafariTerms.endOfContainer, of: SafariTerms.tabs(inWindow: 7))
        let descriptor = Descriptors.descriptor(for: value)
        #expect(descriptor.descriptorType == DescType(typeInsertionLoc))
        #expect(descriptor.forKeyword(Code("kpos").raw)?.enumCodeValue == Code("end ").raw)
    }
}
