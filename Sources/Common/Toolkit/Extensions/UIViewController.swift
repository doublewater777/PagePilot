//
//  Copyright 2026 Readium Foundation. All rights reserved.
//  Use of this source code is governed by the BSD-style license
//  available in the top-level LICENSE file of the project.
//

import Foundation
import UIKit

extension UIViewController {
    func findChildViewController<T: UIViewController>() -> T? {
        for child in children {
            if let found: T = (child as? T) ?? child.findChildViewController() { return found }
        }
        return nil
    }
}
