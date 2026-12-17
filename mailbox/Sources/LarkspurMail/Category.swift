import Foundation

/// Where a message goes in a sorted inbox: messages from people, receipts
/// and orders, news and notices, and offers.
public enum Category: Int, CaseIterable, Sendable {
    case primary = 1, transactions, updates, promotions

    /// Sorts by what the message says of itself, on this computer only.
    public static func of(from: Address, subject: String, preview: String = "", heads: (String) -> String? = { _ in nil }) -> Category {
        let email = from.email.lowercased(), local = String(email.split(separator: "@").first ?? "")
        let text = fold(subject + " " + preview.prefix(400)), title = fold(subject)
        let isList = heads("list-unsubscribe") != nil || heads("list-id") != nil
        let bulk = heads("precedence").map { ["bulk", "list", "junk"].contains($0.trimmingCharacters(in: .whitespaces).lowercased()) } ?? false
        let automatic = heads("auto-submitted").map { !$0.lowercased().hasPrefix("no") } ?? false
        let machine = machines.contains { local == $0 || local.hasPrefix($0 + "-") || local.hasPrefix($0 + ".") || local.hasPrefix($0 + "_") || local.hasSuffix("-" + $0) } || local.contains("noreply") || local.contains("no-reply") || local.contains("donotreply") || local.contains("do-not-reply")
        // Codes to sign in with are wanted at once.
        if has(title, codes) { return .primary }
        // What a person writes is theirs, whatever it is about.
        guard isList || bulk || automatic || machine else { return .primary }
        if has(title, receipts) || !isList && has(text, receipts) { return .transactions }
        if has(text, offers) || subject.contains("%") && has(text, ["off", "rabatt", "remise", "descuento", "reduction", "réduction"]) { return .promotions }
        // Newsletters are news; addresses made for selling are not.
        if isList && (local.hasPrefix("marketing") || local.hasPrefix("promo") || local.hasPrefix("offers") || local.hasPrefix("deals")) { return .promotions }
        return .updates
    }

    private static func fold(_ s: some StringProtocol) -> String { " " + String(s).folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil) + " " }
    private static func has(_ text: String, _ words: [String]) -> Bool { words.contains { text.contains($0) } }

    /// Addresses that no person reads.
    private static let machines = ["noreply", "no-reply", "notifications", "notification", "notify", "alerts", "alert", "news", "newsletter", "updates", "update", "info", "mailer", "mailer-daemon", "postmaster", "bounce", "bounces", "marketing", "promo", "promotions", "offers", "deals", "hello", "team", "support", "service", "billing", "orders", "order", "receipts", "account", "accounts", "security", "digest", "automated"]  // never shown
    private static let codes = ["verification code", "security code", "login code", "sign-in code", "one-time code", "one-time password", "bestatigungscode", "sicherheitscode", "code de verification", "code de securite", "codigo de verificacion", "codigo de seguridad"]  // never shown
    private static let receipts = [
        "receipt", "your order", "order confirmation", "order #", "order no", "has shipped", "shipped", "out for delivery", "delivered", "delivery", "tracking number", "invoice", "payment received", "your payment", "payment confirmation", "refund", "booking confirmation", "reservation", "your booking", "itinerary", "e-ticket", "boarding pass", "statement is ready", "your bill", "subscription renewal", "purchase",  // never shown
        "bestellung", "rechnung", "zahlungsbestatigung", "zahlung", "versandbestatigung", "versendet", "zugestellt", "lieferung", "buchungsbestatigung", "quittung", "kassenbon",  // never shown
        "commande", "facture", "paiement", "recu ", "expedie", "livraison", "livre ", "confirmation de reservation", "remboursement",  // never shown
        "pedido", "factura", "pago", "recibo", "enviado", "entrega", "entregado", "confirmacion de reserva", "reembolso",  // never shown
    ]
    private static let offers = [
        " sale ", "% off", "discount", "coupon", "promo code", "deal", "offer", "limited time", "free shipping", "save up to", "black friday", "cyber monday", "last chance", "ends tonight", "ends today", "don't miss", "dont miss", "new arrivals", "shop now", "exclusive",  // never shown
        "angebot", "rabatt", "gutschein", "sonderangebot", "nur heute", "versandkostenfrei", "jetzt kaufen", "sparen",  // never shown
        "offre", "promotion", "soldes", "bon de reduction", "code promo", "livraison gratuite", "derniere chance",  // never shown
        "oferta", "descuento", "cupon", "rebajas", "envio gratis", "ultima oportunidad", "promocion",  // never shown
    ]
}
