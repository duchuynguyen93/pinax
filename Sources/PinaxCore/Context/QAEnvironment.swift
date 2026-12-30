import Foundation

/// Cửa duy nhất đọc biến môi trường QA (`PINAX_QA_*`, `PINAX_OPEN`). Bản phát hành không đọc: chỉ có ở bản debug
/// hoặc bản release build bằng `./build.sh qa` (`-DPINAX_QA`).
public enum QAEnv {
    public static func value(_ key: String) -> String? {
        #if DEBUG || PINAX_QA
        return ProcessInfo.processInfo.environment[key]
        #else
        return nil
        #endif
    }
}
