import Foundation

extension LocalizedStringResource {
    /// The text in English, for the log, so a log reads the same whatever language the app shows.
    var english: String {
        var resource = self
        resource.locale = Locale(identifier: "en")
        return String(localized: resource)
    }
}

extension String {
    /// An English word that saved provider data carries, such as a value's unit, read in the app's language.
    /// Declare the word as a `LocalizedStringResource` where it is written, so the string catalog lists it.
    var localized: String { String(localized: LocalizationValue(self)) }
}

/// An error that tells the user what went wrong in the app's language and the log in English.
protocol UserFacingError: LocalizedError {
    var message: LocalizedStringResource { get }
}

extension UserFacingError {
    var errorDescription: String? { String(localized: message) }
}

extension Error {
    /// What the log records: English for the app's own errors, the system's description for the rest.
    var logDescription: String {
        (self as? UserFacingError)?.message.english ?? localizedDescription
    }
}
