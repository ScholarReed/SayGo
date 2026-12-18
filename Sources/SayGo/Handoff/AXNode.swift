import ApplicationServices
import Foundation

struct AXNode {
    let element: AXUIElement
    private let attributes: [String: AnyObject]

    static let tree = [kAXRoleAttribute, kAXChildrenAttribute, "AXHidden", kAXEnabledAttribute]
    static let geometry = [kAXSizeAttribute, kAXPositionAttribute]
    static let button = [kAXTitleAttribute, kAXDescriptionAttribute, "AXLabel", kAXHelpAttribute] + geometry

    init(_ element: AXUIElement, _ keys: [String]) {
        self.element = element
        AXUIElementSetMessagingTimeout(element, 0.18)
        var response: CFArray?
        var values: [String: AnyObject] = [:]
        if AXUIElementCopyMultipleAttributeValues(element, keys as CFArray, [], &response) == .success,
            let result = response as? [AnyObject], result.count == keys.count
        {
            for (key, item) in zip(keys, result) {
                if CFGetTypeID(item) == AXValueGetTypeID(),
                    AXValueGetType(unsafeDowncast(item, to: AXValue.self)) == .axError
                {
                    continue
                }
                values[key] = item
            }
        }
        attributes = values
    }

    subscript(_ key: String) -> AnyObject? { attributes[key] }
    var hidden: Bool { attributes["AXHidden"] as? Bool == true }
    var enabled: Bool { attributes[kAXEnabledAttribute] as? Bool != false }
    var role: String? { string(kAXRoleAttribute) }
    var children: [AXUIElement] { attributes[kAXChildrenAttribute] as? [AXUIElement] ?? [] }
    var editable: Bool { attributes["AXEditable"] as? Bool != false }
    var minimized: Bool { attributes[kAXMinimizedAttribute] as? Bool == true }
    func string(_ key: String) -> String? { attributes[key] as? String }
    var frame: CGRect? {
        guard let size = attributes[kAXSizeAttribute], CFGetTypeID(size) == AXValueGetTypeID(),
            let position = attributes[kAXPositionAttribute], CFGetTypeID(position) == AXValueGetTypeID()
        else { return nil }
        var rect = CGRect.zero
        guard AXValueGetValue(unsafeDowncast(size, to: AXValue.self), .cgSize, &rect.size),
            AXValueGetValue(unsafeDowncast(position, to: AXValue.self), .cgPoint, &rect.origin)
        else { return nil }
        return rect
    }

    func action(enabled: Bool) -> LauncherState.Button? {
        let labels = [kAXTitleAttribute, kAXDescriptionAttribute, "AXLabel"].compactMap(string)
        if let match = LauncherState.Button(labels, frame: frame, enabled: enabled) { return match }
        guard let help = string(kAXHelpAttribute) else { return nil }
        return LauncherState.Button([help], frame: frame, enabled: enabled)
    }
}
