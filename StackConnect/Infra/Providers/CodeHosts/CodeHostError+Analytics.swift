import Foundation

extension CodeHostError {

    /// The failure reported with an action's `failure` result: a category,
    /// the HTTP status when it says something, never a URL or a message.
    var analyticsFailure: AnalyticsFailure {
        switch self {
        case .invalidToken:
            return AnalyticsFailure(category: .invalidCredentials, httpStatus: 401)
        case .missingScope:
            return AnalyticsFailure(category: .forbidden, httpStatus: 403)
        case .organizationNotFound, .instanceNotFound, .notFound:
            return AnalyticsFailure(category: .validation, errorCode: category)
        case .rateLimited:
            return AnalyticsFailure(category: .unknown, httpStatus: 429, errorCode: category)
        case .offline, .network:
            return AnalyticsFailure(category: .network)
        case .server(let statusCode):
            return AnalyticsFailure(category: .server, httpStatus: statusCode)
        case .invalidResponse:
            return AnalyticsFailure(category: .server, errorCode: category)
        case .actionRejected:
            return AnalyticsFailure(category: .validation, errorCode: category)
        }
    }
}
