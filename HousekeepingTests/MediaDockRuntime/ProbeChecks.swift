import Foundation
import Darwin
@main struct ProbeChecks {
    static func main() {
        var fails=0
        func check(_ name:String,_ ok:Bool){ print("\(ok ? "PASS" : "FAIL") \(name)"); if !ok{fails += 1} }
        let noisy=runShortCommand("/usr/bin/awk",["BEGIN{ for(i=0;i<200000;i++)printf \"z\"}"])
        check("no deadlock or false timeout above system pipe capacity",noisy.status==0 && noisy.output.utf8.count==200000)
        let over=runShortCommand("/usr/bin/awk",["BEGIN{ for(i=0;i<280000;i++)printf \"z\"}"])
        check("oversized probe fails explicitly without retaining unlimited output",over.status != 0 && over.output.contains("exceeded"))
        let start=ProcessInfo.processInfo.systemUptime
        let child=runShortCommand("/bin/sh",["-c","(/bin/sleep 3) & printf 'done'"])
        check("short probe exit not held hostage by inherited pipe",child.output=="done" && ProcessInfo.processInfo.systemUptime-start<1.6)
        exit(fails==0 ? 0 : 1)
    }
}
