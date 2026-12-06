import Foundation
import Testing
@testable import TideKit

/// Synthetic rows in the shape of a comdirect "Umsätze" export (no real data).
@Suite("comdirect")
struct ComdirectTests {
    static let csv = """
    ;
    "Umsätze Girokonto";"Zeitraum: 01.05.2026 - 06.12.2026";
    "Neuer Kontostand";"100,00 EUR";

    "Buchungstag";"Wertstellung (Valuta)";"Vorgang";"Buchungstext";"Umsatz in EUR";
    "06.11.2026";"06.11.2026";"Übertrag / Überweisung";"Auftraggeber: Max Muster Buchungstext: Taschengeld Ref. AAA111/1";"25,00";
    "02.11.2026";"02.11.2026";"Kartenverfügung";" Buchungstext: SHOPCO RTL-S96SAY87, DUBLIN IE Karte Nr. 1234 56XX XXXX 7890 Kartenzahlung comdirect Visa-Debitkarte 2026-10-29 00:00:00 Ref. BBB222/2";"-10,00";
    "01.10.2026";"01.10.2026";"Übertrag / Überweisung - Echtzeit";"Empfänger: ERIKA BEISPIEL Kto/IBAN: DE00123456780000000000 BLZ/BIC: REVODEB2  Buchungstext: lunch Ref. CCC333/1";"-225,00";
    "14.05.2026";"14.05.2026";"Auszahlung GAA";"Auftraggeber: COMDIRECT Buchungstext: Bank, 650 DE Karte Nr. 1234 56XX XXXX 7890 Bargeldauszahlung Ref. DDD444/3";"-20,00";
    "04.05.2026";"04.05.2026";"Lastschrift / Belastung";"Auftraggeber: SUPERMARKT 12 BERLIN Buchungstext: SUPERMARKT 12 BERLIN, BERLIN DE Karte Nr. 1234 56XX XXXX 7890 Kartenzahlung comdirect Visa-Debitkarte 2026-05-01 00:00:00 Ref. EEE555/4";"-121,42";

    "Alter Kontostand";"546,29 EUR";

    "Umsätze Tagesgeld PLUS-Konto";"Zeitraum: 01.05.2026 - 06.12.2026";

    "Keine Umsätze vorhanden.";
    """

    @Test func recognizesTheFileAndItsRows() throws {
        let table = try #require(CSVTable.parse(Self.csv))
        #expect(Comdirect.isExport(table))
        #expect(!Sparkasse.isExport(table))
        #expect(!Revolut.isExport(table))
        let parsed = Comdirect.parse(table)
        #expect(parsed.rows.count == 5)
        #expect(parsed.skipped.isEmpty)
        #expect(Comdirect.sections(in: parsed.rows) == ["Girokonto"])
        #expect(parsed.rows.map(\.amount) == [25, -10, -225, -20, Decimal(string: "-121.42")!])
    }

    @Test func readsTransfersCardsAndCash() throws {
        let rows = Comdirect.parse(try #require(CSVTable.parse(Self.csv))).rows
        #expect(rows[0].counterparty == "Max Muster")
        #expect(rows[0].memo == "Taschengeld")
        #expect(rows[0].id == "comdirect|Girokonto|AAA111/1")
        #expect(rows[0].isTransfer && !rows[0].isCardPayment)

        #expect(rows[1].isCardPayment)
        #expect(rows[1].merchant == "Shopco")
        // The card date, not the booking day.
        let day = Calendar.current.component(.day, from: rows[1].date)
        #expect(day == 29)
        #expect(Calendar.current.component(.day, from: rows[1].bookingDate) == 2)

        #expect(rows[2].counterparty == "ERIKA BEISPIEL")
        #expect(rows[2].iban == "DE00123456780000000000")

        #expect(rows[3].isCashWithdrawal)
        #expect(rows[4].merchant == "Supermarkt Berlin" || rows[4].merchant == "Supermarkt")
        #expect(Comdirect.names(in: rows).contains(Comdirect.cashName))
        #expect(Comdirect.names(in: rows).contains("Max Muster"))
    }

    @Test func planTurnsRowsIntoItems() throws {
        let rows = Comdirect.parse(try #require(CSVTable.parse(Self.csv))).rows
        let giro = "acct-giro", wallet = "acct-wallet", revolut = "acct-revolut"
        let items = Comdirect.plan(rows, accountForSection: ["Girokonto": giro],
                                   accountForName: [Revolut.nameKey(Comdirect.cashName): wallet,
                                                    Revolut.nameKey("ERIKA BEISPIEL"): revolut],
                                   incoming: [Revolut.nameKey("Max Muster"): .paidBy("Max")])
        #expect(items[0].kind == .transfer && items[0].paidBy == "Max" && items[0].toAccount == giro && items[0].account == nil)
        #expect(items[1].kind == .expense && items[1].isCardPayment && items[1].payee == "Shopco")
        #expect(items[2].kind == .transfer && items[2].account == giro && items[2].toAccount == revolut)
        #expect(items[3].kind == .transfer && items[3].toAccount == wallet)

        let income = Comdirect.plan(rows, accountForSection: ["Girokonto": giro], accountForName: [:])
        #expect(income[0].kind == .income && income[0].amount == 25)
        let skipped = Comdirect.plan(rows, accountForSection: ["Girokonto": giro], accountForName: [:],
                                     incoming: [Revolut.nameKey("Max Muster"): .skip])
        #expect(skipped[0].kind == .skip)
        let unmapped = Comdirect.plan(rows, accountForSection: [:], accountForName: [:])
        #expect(unmapped[1].note?.contains("Girokonto") == true)
    }
}
