import Foundation

public enum MacRuntime {
    public static var assets: URL? {
        Bundle.module.url(forResource: "Native", withExtension: nil)?.appendingPathComponent("vendor")
    }
}
