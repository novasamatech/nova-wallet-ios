import UIKit

extension UIApplication {
    var novaWindow: UIWindow? {
        delegate?.window ?? nil
    }

    var tabBarController: MainTabBarViewController? {
        rootContainer?
            .children
            .first(where: { $0 is UITabBarController }) as? MainTabBarViewController
    }

    var rootContainer: NovaMainAppContainerViewController? {
        novaWindow?.rootViewController as? NovaMainAppContainerViewController
    }
}
