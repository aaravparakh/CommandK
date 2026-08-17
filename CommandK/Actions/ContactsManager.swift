import Contacts
import AppKit

/// Read-only Contacts lookup. Unlike the other managers, this one is
/// intentionally NOT gated behind a confirm/cancel UI — it doesn't change
/// anything, it just resolves a name to phone numbers/emails so Gemini can
/// propose a `send_message` action with an actual handle instead of
/// guessing or refusing outright.
final class ContactsManager {
    static let shared = ContactsManager()

    private let store = CNContactStore()

    private init() {}

    enum ContactsError: Error, LocalizedError {
        case accessDenied

        var errorDescription: String? {
            "Command-K doesn't have Contacts access. Open System Settings > Privacy & Security > Contacts to grant it."
        }
    }

    struct Match {
        let name: String
        let phoneNumbers: [String]
        let emails: [String]
    }

    var authorizationStatus: CNAuthorizationStatus {
        CNContactStore.authorizationStatus(for: .contacts)
    }

    @discardableResult
    func requestAccessIfNeeded() async -> Bool {
        switch authorizationStatus {
        case .authorized:
            return true
        case .notDetermined:
            return (try? await store.requestAccess(for: .contacts)) ?? false
        default:
            return false
        }
    }

    static func openContactsPrivacySettings() {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Contacts") else {
            return
        }
        NSWorkspace.shared.open(url)
    }

    func lookup(name: String) throws -> [Match] {
        guard authorizationStatus == .authorized else {
            throw ContactsError.accessDenied
        }

        let keys: [CNKeyDescriptor] = [
            CNContactGivenNameKey as CNKeyDescriptor,
            CNContactFamilyNameKey as CNKeyDescriptor,
            CNContactPhoneNumbersKey as CNKeyDescriptor,
            CNContactEmailAddressesKey as CNKeyDescriptor,
            CNContactFormatter.descriptorForRequiredKeys(for: .fullName)
        ]

        let predicate = CNContact.predicateForContacts(matchingName: name)
        let contacts = try store.unifiedContacts(matching: predicate, keysToFetch: keys)

        return contacts.map { contact in
            Match(
                name: CNContactFormatter.string(from: contact, style: .fullName) ?? name,
                phoneNumbers: contact.phoneNumbers.map { $0.value.stringValue },
                emails: contact.emailAddresses.map { $0.value as String }
            )
        }
    }
}
