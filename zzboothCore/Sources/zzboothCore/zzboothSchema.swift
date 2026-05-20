import Foundation
import SwiftData

public enum zzboothSchema {
    public static let models: [any PersistentModel.Type] = [
        Session.self,
        Frame.self,
        PrintOrder.self,
    ]
}
