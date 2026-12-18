import Foundation
import Testing

@testable import SafariMCPCore

@Suite("The dictionary of the installed Safari", .enabled(if: SdefModel.locate() != nil, "Safari is not installed here"))
struct SdefTests {

    private static let model: SdefModel? = {
        guard let url = SdefModel.locate() else { return nil }
        return try? SdefModel.load(url)
    }()

    private func dictionary() throws -> SdefModel {
        try #require(Self.model, "the scripting dictionary of Safari could not be read")
    }

    private func typeMatches(_ kind: Kind, _ found: SdefProperty) -> Bool {
        switch kind {
        case .text: return found.types == ["text"]
        case .integer: return found.types == ["integer"]
        case .number: return found.types == ["number"]
        case .boolean: return found.types == ["boolean"]
        case .date: return found.types == ["date"]
        case .rectangle: return found.types == ["rectangle"]
        case .reference(let name): return found.types == [name]
        case .choice(let name): return found.types == [name]
        }
    }

    private func check(_ definition: PropertyDefinition, in owner: SdefClass, as label: String) {
        guard let found = owner.properties.first(where: { $0.name == definition.name }) else {
            Issue.record("\(label) has no property \(definition.name) in the dictionary")
            return
        }
        #expect(found.code == definition.code.description, "\(label).\(definition.name): code")
        #expect(!found.readOnly == definition.writable, "\(label).\(definition.name): writable")
        #expect(typeMatches(definition.kind, found), "\(label).\(definition.name): type \(found.types)")
    }

    @Test("Every class this server names has the four-character code the dictionary gives it")
    func classCodes() throws {
        let sdef = try dictionary()
        for (name, code) in SafariTerms.classes {
            #expect(sdef.classes[name]?.code == code.description, "class \(name)")
        }
    }

    @Test("Every property is on its class with its code, its type and its access exactly as the dictionary has them")
    func properties() throws {
        let sdef = try dictionary()
        var checked = 0
        for (owner, definitions) in SafariTerms.propertyTerms {
            let found = try #require(sdef.classes[owner], "class \(owner)")
            for definition in definitions {
                check(definition, in: found, as: owner)
                checked += 1
            }
        }
        #expect(checked == SafariTerms.propertyTerms.flatMap(\.definitions).count && checked > 20)
    }

    @Test("Every key of the print settings record is in the dictionary with its code and type")
    func printSettings() throws {
        let sdef = try dictionary()
        let record = try #require(sdef.records["print settings"], "no record type print settings")
        #expect(record.code == "pset")
        for definition in SafariTerms.printSettingsTerms {
            check(definition, in: record, as: "print settings")
        }
        #expect(record.properties.count == SafariTerms.printSettingsTerms.count)
    }

    @Test("Every element this server reaches through a container is an element of that container")
    func elements() throws {
        let sdef = try dictionary()
        for (owner, element) in SafariTerms.elementTerms {
            #expect(sdef.classes[owner]?.elements.contains(element) == true, "\(owner) has no element \(element)")
        }
    }

    @Test("Every command is in the dictionary with its event class, event id and each parameter's code")
    func commands() throws {
        let sdef = try dictionary()
        for command in SafariTerms.Commands.all {
            let code = command.eventClass.description + command.eventID.description
            if command.name == "get" || command.name == "set" {
                #expect(sdef.commands[command.name] == nil && ["coregetd", "coresetd"].contains(code))
                continue
            }
            let found = try #require(sdef.commands[command.name], "no command \(command.name)")
            #expect(found.code == code, "command \(command.name): \(code)")
            for (name, parameterCode) in command.parameters {
                #expect(found.parameters[name] == parameterCode.description, "command \(command.name) parameter \(name)")
            }
        }
    }

    @Test("Every enumeration is in the dictionary, and each case has the code and name it has there")
    func enumerations() throws {
        let sdef = try dictionary()
        for enumeration in SafariTerms.enumerations {
            let found = try #require(sdef.enumerations[enumeration.sdefName], "\(enumeration.sdefName)")
            #expect(found.cases.count == enumeration.cases.count, "\(enumeration.sdefName): case count")
            for (name, code) in enumeration.cases {
                #expect(found.cases[name] == code.description, "\(enumeration.sdefName).\(name)")
            }
        }
    }

    @Test("The names a tool accepts for the print error handling are the dictionary's enumerators")
    func printErrorHandlingNames() {
        #expect(PrintErrorHandling.allCases.map(\.rawValue) == SafariTerms.printingErrorHandling.cases.map(\.name))
    }
}
