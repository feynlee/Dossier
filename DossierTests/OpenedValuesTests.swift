import Foundation
import Testing
@testable import Dossier

/// What stays open in memory, and when it goes.
struct OpenedValuesTests {
    let name = Data("sealed name".utf8), passport = Data("sealed passport".utf8)

    @Test func ordinaryValuesStayOnlyWhileDossierIsOpen() {
        var opened = OpenedValues()
        opened.keep("Mei", for: name)
        #expect(opened.ordinary.isEmpty, "nothing stays before Dossier is unlocked")
        opened.startKeepingOrdinary()
        opened.keep("Mei", for: name)
        #expect(opened.ordinary[name] == "Mei")
        opened.stopKeepingOrdinary()
        #expect(opened.ordinary.isEmpty, "locking drops them")
        opened.keep("Mei", for: name)
        #expect(opened.ordinary.isEmpty, "and none stay until the next unlock")
    }

    @Test func aMemoryWarningDropsOrdinaryValuesOnly() {
        var opened = OpenedValues()
        opened.startKeepingOrdinary()
        opened.startKeepingNumbers()
        opened.keep("Mei", for: name)
        opened.keep(number: "X1234567", for: passport)
        opened.dropOrdinary()
        #expect(opened.ordinary.isEmpty)
        #expect(opened.numbers[passport] == "X1234567")
        opened.keep("Mei", for: name)
        #expect(opened.ordinary[name] == "Mei", "values stay again once a screen opens them")
    }

    @Test func numbersStayOnlyWhileTheirCheckDoes() {
        var opened = OpenedValues()
        opened.startKeepingOrdinary()
        opened.keep(number: "X1234567", for: passport)
        #expect(opened.numbers.isEmpty, "no check, no numbers")
        opened.startKeepingNumbers([passport: "X1234567"])
        #expect(opened.numbers[passport] == "X1234567", "the numbers that the check opened as it started")
        opened.stopKeepingNumbers()
        #expect(opened.numbers.isEmpty)
        #expect(!opened.keepsNumbers)
    }

    @Test func theNumbersOnScreenOpenFirst() {
        var opened = OpenedValues()
        let sealed = (0..<OpenedValues.wantedLimit + 3).map { Data("number \($0)".utf8) }
        for data in sealed { opened.want(data) }
        #expect(opened.wantedNumbers.count == OpenedValues.wantedLimit)
        #expect(opened.wantedNumbers.last == sealed.last)
        opened.want(sealed[10])
        opened.want(sealed[10])
        #expect(opened.wantedNumbers.last == sealed[10], "asked for again: on screen now")
        #expect(opened.wantedNumbers.count == OpenedValues.wantedLimit, "and in the list once")
        opened.startKeepingNumbers()
        #expect(opened.wantedNumbers.isEmpty)
        opened.want(sealed[0])
        #expect(opened.wantedNumbers.isEmpty, "with a check, numbers open when a screen shows them")
    }

    @Test func deletingEverythingLeavesNothingOpen() {
        var opened = OpenedValues()
        opened.startKeepingOrdinary()
        opened.startKeepingNumbers([passport: "X1234567"])
        opened.keep("Mei", for: name)
        opened.dropAll()
        #expect(opened.ordinary.isEmpty && opened.numbers.isEmpty)
    }

    @Test func aNewCheckKeepsTheNumbersOfTheOneBefore() {
        var opened = OpenedValues()
        opened.startKeepingNumbers([passport: "X1234567"])
        opened.startKeepingNumbers([name: "42"])
        #expect(opened.numbers == [passport: "X1234567", name: "42"])
    }
}
