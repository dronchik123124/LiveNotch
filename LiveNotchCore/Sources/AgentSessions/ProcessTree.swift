import Darwin

/// Who has started whom.
public enum ProcessTree {
    private static let shells: Set = ["sh", "zsh", "bash", "fish", "dash", "ksh", "csh", "tcsh", "nu", "env"]

    /// Works for the processes of root too, and `login` between a terminal and its shell is one of them.
    public static func parent(of process: Int32) -> Int32? { info(of: process)?.kp_eproc.e_ppid }

    /// The program that has started this one, past the shells that only carried its command.
    public static func starter() -> Int32? {
        var process = getppid()
        // One shell is usual and two are possible, the limit only guards against a loop
        for _ in 0..<8 {
            guard process > 1, var info = info(of: process) else { return nil }
            let name = withUnsafeBytes(of: &info.kp_proc.p_comm) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
            // A login shell has a dash before its name
            guard shells.contains(name.hasPrefix("-") ? String(name.dropFirst()) : name) else { return process }
            process = info.kp_eproc.e_ppid
        }
        return nil
    }

    private static func info(of process: Int32) -> kinfo_proc? {
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        var name = [CTL_KERN, KERN_PROC, KERN_PROC_PID, process]
        guard sysctl(&name, UInt32(name.count), &info, &size, nil, 0) == 0, size > 0 else { return nil }
        return info
    }
}
