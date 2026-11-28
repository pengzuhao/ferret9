import Darwin

public enum PeerGate {
    public static func allowsMaterial(peer: uid_t, console: uid_t) -> Bool {
        console != 0 && peer == console
    }

    public static func allows(fd: Int32) -> Bool {
        var peer: uid_t = 0
        var gid: gid_t = 0
        guard getpeereid(fd, &peer, &gid) == 0 else { return false }
        var info = stat()
        guard stat("/dev/console", &info) == 0 else { return false }
        return allowsMaterial(peer: peer, console: info.st_uid)
    }
}
