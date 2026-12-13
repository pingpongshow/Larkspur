import CWayland
import Foundation

extension Application {
    /// A pass for another app that is about to start or to show something, so
    /// that its window may come to the front. Goes in its environment as
    /// XDG_ACTIVATION_TOKEN. Nil if the window server has none.
    public func activationToken(for app: String = "", _ completion: @escaping (String?) -> Void) {
        guard let activation else { return completion(nil) }
        let request = ActivationRequest(completion)
        let token = xdg_activation_v1_get_activation_token(activation)
        xdg_activation_token_v1_add_listener(token, ActivationRequest.listener, Unmanaged.passRetained(request).toOpaque())
        xdg_activation_token_v1_set_serial(token, lastSerial, seat)
        if !app.isEmpty { xdg_activation_token_v1_set_app_id(token, app) }
        xdg_activation_token_v1_commit(token)
    }
}

private final class ActivationRequest {
    let completion: (String?) -> Void
    init(_ completion: @escaping (String?) -> Void) { self.completion = completion }

    static let listener = Listeners.make(xdg_activation_token_v1_listener(
        done: { data, token, text in
            let request = Unmanaged<ActivationRequest>.fromOpaque(data!).takeRetainedValue()
            xdg_activation_token_v1_destroy(token)
            request.completion(text.map { String(cString: $0) })
        }))
}
