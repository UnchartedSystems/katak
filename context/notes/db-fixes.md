# DB Considerations

 - JNI native access warnings (JEP 472): sqlite-jdbc loads native C bindings, so JDK 25 prints warnings unless you `pass --enable-native-access=ALL-UNNAMED (or set Enable-Native-Access: ALL-UNNAMED` in the uberjar manifest).
 - Enable WAL mode immediately: Run PRAGMA journal_mode = WAL; and PRAGMA synchronous = NORMAL;. Without WAL, writes lock out readers; with WAL, concurrent reads and writes don't block each other.
 - Split your connection pools (or serialize writes): SQLite only allows one writer at a time. Give your app a single-connection write pool (size 1) and a separate read-only pool (e.g., 2–4 connections), plus PRAGMA busy_timeout = 5000;
 - Use BEGIN IMMEDIATE for move submissions: Submitting a move is a classic read-modify-write (check whose turn it is, validate legality, append move, flip turn). Starting write transactions with BEGIN IMMEDIATE prevents two simultaneous requests from reading the same board state and tripping a lock upgrade error.
 - Plan for persistent disk & backups: Host on a straightforward VPS (Hetzner, DigitalOcean, etc.) or a platform with persistent volumes—not stateless ephemeral containers—and pair it with continuous streaming backups like Litestream.
