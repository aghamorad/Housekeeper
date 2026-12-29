import Foundation
import Darwin
@main struct TimeoutChecks {
    static func main() {
        let start=ProcessInfo.processInfo.systemUptime
        let result=runShortCommand("/bin/sh",["-c","trap '' INT TERM; exec /bin/sleep 5"],timeout:0.25)
        let ok=result.status == -2 && ProcessInfo.processInfo.systemUptime-start < 2
        print("\(ok ? "PASS" : "FAIL") stuck version probe returns a failure by the deadline")
        exit(ok ? 0 : 1)
    }
}
