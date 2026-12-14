import Foundation

// Integration checks for the database bridge. SQLite always runs; the
// servers only when set:
//   WINK_TEST_MYSQL=127.0.0.1:33061    (user root, no password, database shop)
//   WINK_TEST_SSH=localhost            (optional: also test SSH tunnels, and SQLite over SSH)
//   WINK_TEST_POSTGRES=127.0.0.1:5432  (Tests/fixtures/database-shop-postgres.sql loaded; trust sign-in for
//                                      WINK_TEST_POSTGRES_USER, default postgres; scramuser and md5user use passwords)
@main struct Checks {
  @MainActor static func main() async throws {
    try await sqliteChecks()
    try await remoteSQLiteChecks()
    try await postgresChecks()
    try await mysqlChecks()
  }

  @MainActor static func mysqlChecks() async throws {
    guard let target = ProcessInfo.processInfo.environment["WINK_TEST_MYSQL"] else {
      print("SKIP: MySQL bridge checks (set WINK_TEST_MYSQL=host:port)"); return
    }
    let parts = target.split(separator: ":")
    let host = String(parts[0]), port = Int(parts.count > 1 ? parts[1] : "3306")!
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("wink-db-checks-" + UUID().uuidString)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    DatabaseWorkbench.storeOverride = dir.appendingPathComponent("databases.json")

    var count = 0
    func check(_ condition: Bool, _ note: @autoclosure () -> String = "", line: Int = #line) {
      if !condition { print("FAIL line \(line): \(note())"); exit(1) }
      count += 1
    }
    func rows(_ reply: Any) -> [[Any]] { (reply as? [String: Any])?["rows"] as? [[Any]] ?? [] }

    var direct = DatabaseConnection()
    direct.id = "direct"; direct.owner = "org.example.dbcheck"; direct.host = host; direct.port = port
    direct.user = "root"; direct.database = "shop"
    var other = direct; other.id = "other-app"; other.owner = "org.example.else"
    var readOnly = direct; readOnly.id = "ro"; readOnly.readOnly = true
    var tunneled = direct; tunneled.id = "ssh"; tunneled.ssh = ProcessInfo.processInfo.environment["WINK_TEST_SSH"] ?? ""
    tunneled.host = "127.0.0.1"
    var badSSH = direct; badSSH.id = "badssh"; badSSH.ssh = "nobody@127.0.0.1:1"
    let encoder = JSONEncoder(); encoder.dateEncodingStrategy = .iso8601
    try encoder.encode([direct, other, readOnly, tunneled, badSSH]).write(to: DatabaseWorkbench.storeOverride!)

    let db = DatabaseWorkbench(appName: "Checks", owner: "org.example.dbcheck")

    // Apps see only their own connections, and never a password.
    let list = try await db.call("database.connections", [:]) as! [[String: Any]]
    check(list.count == 4 && !list.contains { $0["id"] as? String == "other-app" }, "\(list)")
    check(list.allSatisfy { $0["password"] == nil })
    do { _ = try await db.call("database.open", ["id": "other-app"]); check(false, "opened another app's connection") }
    catch { check("\(error.localizedDescription)".contains("no longer exists")) }
    do { _ = try await db.call("database.query", ["sql": "SELECT 1"]); check(false) }
    catch { check(error.localizedDescription.contains("Open a connection")) }

    // Open, query with params, session state.
    let opened = try await db.call("database.open", ["id": "direct"]) as! [String: Any]
    check((opened["version"] as? String)?.isEmpty == false && opened["database"] as? String == "shop", "\(opened)")
    var r = try await db.call("database.query", ["sql": "SELECT email FROM customers WHERE name = ?", "params": ["Linus"]])
    check(rows(r).first?.first as? String == "linus@example.com", "\(r)")
    _ = try await db.call("database.query", ["sql": "SET @wink_check = 42"])
    r = try await db.call("database.query", ["sql": "SELECT @wink_check"])
    check(rows(r).first?.first as? String == "42", "session variables persist")
    _ = try await db.call("database.query", ["sql": "CREATE TEMPORARY TABLE wink_tmp (id INT PRIMARY KEY, v VARCHAR(10))"])

    // Transactions are all-or-nothing.
    let good: [[String: Any]] = [["sql": "INSERT INTO wink_tmp VALUES (?, ?)", "params": ["1", "a"]],
                                 ["sql": "INSERT INTO wink_tmp VALUES (?, ?)", "params": ["2", NSNull()]]]
    let exec = try await db.call("database.execute", ["statements": good]) as! [String: Any]
    check(exec["affected"] as? [Int] == [1, 1], "\(exec)")
    do {
      _ = try await db.call("database.execute", ["statements": [["sql": "UPDATE wink_tmp SET v = 'z' WHERE id = 1"], ["sql": "INSERT INTO wink_tmp VALUES (1, 'dup')"]]])
      check(false, "duplicate key should fail")
    } catch { check(error.localizedDescription.contains("Statement 2"), error.localizedDescription) }
    r = try await db.call("database.query", ["sql": "SELECT v FROM wink_tmp ORDER BY id"])
    check(rows(r).first?.first as? String == "a" && rows(r).last?.first is NSNull, "rolled back: \(r)")

    // USE is tracked, so a reconnect returns to the same database.
    _ = try await db.call("database.query", ["sql": "USE analytics"])
    let status = try await db.call("database.status", [:]) as! [String: Any]
    check(status["database"] as? String == "analytics", "\(status)")

    // Cancel stops a long statement on the server, and the session continues.
    let started = Date()
    async let slow: Any = db.call("database.query", ["sql": "SELECT SLEEP(20)"])
    try await Task.sleep(for: .milliseconds(600))
    _ = try await db.call("database.cancel", [:])
    let slowResult = try? await slow
    check(Date().timeIntervalSince(started) < 8, "cancel took \(Date().timeIntervalSince(started))s")
    // SLEEP returns 1 when interrupted instead of erroring; either outcome is fine.
    check(slowResult == nil || rows(slowResult!).first?.first as? String == "1", "\(String(describing: slowResult))")
    r = try await db.call("database.query", ["sql": "SELECT DATABASE()"])
    check(rows(r).first?.first as? String == "analytics", "session kept after cancel: \(r)")

    // Overlapping calls are queued, not rejected.
    async let first: Any = db.call("database.query", ["sql": "SELECT SLEEP(0.3), 1"])
    async let second: Any = db.call("database.query", ["sql": "SELECT 2"])
    let (a, b) = try await (first, second)
    check(rows(a).first?.last as? String == "1" && rows(b).first?.first as? String == "2", "queued: \(a) \(b)")

    // A session the server drops is replaced on the next query, in the same database.
    let thread = ((try await db.call("database.query", ["sql": "SELECT CONNECTION_ID()"])) as! [String: Any])
    let admin = try MySQLClient(transport: SocketTransport(host: host, port: port),
                                options: MySQLConnectOptions(host: host, user: "root", password: "", database: "", ssl: false))
    _ = try admin.query("KILL CONNECTION \(rows(thread).first!.first as! String)")
    admin.quit()
    do { _ = try await db.call("database.query", ["sql": "SELECT 1"]); check(false, "query on a killed session") }
    catch { check(error.localizedDescription.contains("reconnects"), error.localizedDescription) }
    r = try await db.call("database.query", ["sql": "SELECT DATABASE()"])
    check((r as! [String: Any])["reconnected"] as? Bool == true && rows(r).first?.first as? String == "analytics", "\(r)")

    // TLS, and caching_sha2_password both with TLS and with the server's RSA key.
    if let appPassword = ProcessInfo.processInfo.environment["WINK_TEST_APP_PASSWORD"] {
      var tls = direct; tls.id = "tls"; tls.ssl = true; tls.user = "app"
      var rsa = direct; rsa.id = "rsa"; rsa.user = "app"
      let keychain = DatabaseKeychain(service: "Wink Database")
      try keychain.set(appPassword, for: "tls")
      try keychain.set(appPassword, for: "rsa")
      defer { keychain.delete("tls"); keychain.delete("rsa") }
      try encoder.encode([direct, other, readOnly, tunneled, badSSH, tls, rsa]).write(to: DatabaseWorkbench.storeOverride!)
      _ = try await db.call("database.open", ["id": "tls"])
      r = try await db.call("database.query", ["sql": "SHOW SESSION STATUS LIKE 'Ssl_cipher'"])
      check((rows(r).first?.last as? String)?.isEmpty == false, "TLS cipher: \(r)")
      _ = try await db.call("database.open", ["id": "rsa"])
      r = try await db.call("database.query", ["sql": "SELECT CURRENT_USER()"])
      check((rows(r).first?.first as? String)?.hasPrefix("app@") == true, "\(r)")
      print("PASS: TLS and caching_sha2_password (RSA) sign-in")
    }

    // Read-only connections block writes and attempts to lift it.
    _ = try await db.call("database.open", ["id": "ro"])
    for sql in ["UPDATE tags SET color = color", "SET SESSION TRANSACTION READ WRITE"] {
      do { _ = try await db.call("database.query", ["sql": sql]); check(false, sql) }
      catch { check(error.localizedDescription.lowercased().contains("read"), error.localizedDescription) }
    }

    // SSH tunnels.
    if !tunneled.ssh.isEmpty {
      let t = try await db.call("database.open", ["id": "ssh"]) as! [String: Any]
      check(t["database"] as? String == "shop", "\(t)")
      r = try await db.call("database.query", ["sql": "SELECT COUNT(*) FROM orders"])
      check(Int(rows(r).first?.first as? String ?? "") ?? 0 > 0, "\(r)")
      SSHTunnel.closeAll()
      try await Task.sleep(for: .milliseconds(300))
      r = try await db.call("database.query", ["sql": "SELECT 1"])
      check((r as! [String: Any])["reconnected"] as? Bool == true, "tunnel reopened: \(r)")
      print("PASS: SSH tunnel through \(tunneled.ssh)")
    }
    do { _ = try await db.call("database.open", ["id": "badssh"]); check(false) }
    catch { check(error.localizedDescription.hasPrefix("SSH to nobody@127.0.0.1:1 failed"), error.localizedDescription) }

    db.close()
    do { _ = try await db.call("database.connections", [:]); check(false) }
    catch { check(error.localizedDescription.contains("closed")) }
    try? FileManager.default.removeItem(at: dir)
    print("PASS: \(count) database bridge checks against \(target).")
  }

  // MARK: SQLite

  @MainActor static func sqliteChecks() async throws {
    var count = 0
    func check(_ condition: Bool, _ note: @autoclosure () -> String = "", line: Int = #line) {
      if !condition { print("FAIL line \(line): \(note())"); exit(1) }
      count += 1
    }
    func rows(_ reply: Any) -> [[Any]] { (reply as? [String: Any])?["rows"] as? [[Any]] ?? [] }
    func fails(_ db: DatabaseWorkbench, _ sql: String, _ text: String, line: Int = #line) async {
      do { _ = try await db.call("database.query", ["sql": sql]); check(false, "should fail: \(sql)", line: line) }
      catch { check(error.localizedDescription.lowercased().contains(text), "\(sql): \(error.localizedDescription)", line: line) }
    }
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("wink-sqlite-checks-" + UUID().uuidString)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    DatabaseWorkbench.storeOverride = dir.appendingPathComponent("databases.json")
    let file = dir.appendingPathComponent("shop.db").path
    FileManager.default.createFile(atPath: file, contents: nil)

    var rw = DatabaseConnection()
    rw.id = "lite"; rw.owner = "org.example.dbcheck"; rw.kind = "sqlite"; rw.database = file
    check(rw.problem == nil && rw.title == "shop.db", "\(rw.problem ?? rw.title)")
    var ro = rw; ro.id = "lite-ro"; ro.readOnly = true
    var missing = rw; missing.id = "lite-missing"; missing.database = dir.appendingPathComponent("nope.db").path
    let encoder = JSONEncoder(); encoder.dateEncodingStrategy = .iso8601
    try encoder.encode([rw, ro, missing]).write(to: DatabaseWorkbench.storeOverride!)
    let db = DatabaseWorkbench(appName: "Checks", owner: "org.example.dbcheck")
    let list = try await db.call("database.connections", [:]) as! [[String: Any]]
    check(list.first { $0["id"] as? String == "lite" }?["kind"] as? String == "sqlite", "\(list)")

    let opened = try await db.call("database.open", ["id": "lite"]) as! [String: Any]
    check(opened["database"] as? String == "main" && (opened["version"] as? String)?.hasPrefix("3.") == true, "\(opened)")
    _ = try await db.call("database.query", ["sql": "CREATE TABLE items (id INTEGER PRIMARY KEY, name TEXT NOT NULL, price REAL, data BLOB)"])
    var r = try await db.call("database.query", ["sql": "INSERT INTO items (name, price, data) VALUES (?, ?, X'00FF10')", "params": ["it's", "2.5"]]) 
    var reply = r as! [String: Any]
    check(reply["affected"] as? Int == 1 && reply["insertId"] as? String == "1", "\(r)")
    r = try await db.call("database.query", ["sql": "SELECT id, name, price, data, NULL AS empty, 7 / 2.0 AS half FROM items WHERE name = ?", "params": ["it's"]])
    reply = r as! [String: Any]
    let row = rows(r).first ?? []
    check(row.count == 6 && row[0] as? String == "1" && row[1] as? String == "it's" && row[2] as? String == "2.5" && row[4] is NSNull && row[5] as? String == "3.5", "\(r)")
    check((row[3] as? [String: Any])?["$b"] as? String == "AP8Q" && (row[3] as? [String: Any])?["n"] as? Int == 3, "blob: \(row[3])")
    let columns = reply["columns"] as? [[String: Any]] ?? []
    check(columns.first?["table"] as? String == "items" && columns.first?["type"] as? String == "INTEGER" && columns.last?["type"] as? String == "REAL", "\(columns)")
    r = try await db.call("database.query", ["sql": "SELECT count(*) FROM items WHERE name REGEXP ?", "params": ["^it"]])
    check(rows(r).first?.first as? String == "1", "regexp: \(r)")

    // Transactions are all-or-nothing.
    let exec = try await db.call("database.execute", ["statements": [["sql": "INSERT INTO items (name) VALUES (?)", "params": ["b"]],
                                                                     ["sql": "UPDATE items SET price = ? WHERE id = ?", "params": [NSNull(), "1"]]]]) as! [String: Any]
    check(exec["affected"] as? [Int] == [1, 1] && exec["insertId"] as? String == "2", "\(exec)")
    do {
      _ = try await db.call("database.execute", ["statements": [["sql": "UPDATE items SET name = 'z' WHERE id = 1"], ["sql": "INSERT INTO items (id, name) VALUES (1, 'dup')"]]])
      check(false, "duplicate key should fail")
    } catch { check(error.localizedDescription.contains("Statement 2"), error.localizedDescription) }
    r = try await db.call("database.query", ["sql": "SELECT name FROM items WHERE id = 1"])
    check(rows(r).first?.first as? String == "it's", "rolled back: \(r)")

    // The app reaches this file only.
    let other = dir.appendingPathComponent("other.db").path
    await fails(db, "ATTACH DATABASE '\(other)' AS other", "not authorized")
    await fails(db, "VACUUM INTO '\(other)'", "authoriz")
    check(!FileManager.default.fileExists(atPath: other), "VACUUM INTO wrote a file")
    await fails(db, "SELECT fts3_tokenizer('simple')", "authoriz")
    await fails(db, "PRAGMA writable_schema = ON", "not authorized")
    await fails(db, "USE other", "one database")

    // Cancel interrupts a long statement; the connection stays usable.
    let started = Date()
    async let slow: Any = db.call("database.query", ["sql": "WITH RECURSIVE n(i) AS (SELECT 1 UNION ALL SELECT i + 1 FROM n) SELECT count(*) FROM n"])
    try await Task.sleep(for: .milliseconds(400))
    _ = try await db.call("database.cancel", [:])
    let stopped = try? await slow
    check(stopped == nil && Date().timeIntervalSince(started) < 5, "cancel took \(Date().timeIntervalSince(started))s")
    r = try await db.call("database.query", ["sql": "SELECT count(*) FROM items"])
    check(rows(r).first?.first as? String == "2", "after cancel: \(r)")

    // Read-only opens the file read-only.
    _ = try await db.call("database.open", ["id": "lite-ro"])
    await fails(db, "DELETE FROM items", "readonly")
    r = try await db.call("database.query", ["sql": "SELECT count(*) FROM items"])
    check(rows(r).first?.first as? String == "2")
    do { _ = try await db.call("database.open", ["id": "lite-missing"]); check(false) }
    catch { check(error.localizedDescription.contains("no SQLite database"), error.localizedDescription) }
    db.close()
    print("PASS: \(count) SQLite bridge checks.")
  }

  // MARK: SQLite through a sqlite3 shell (SQLite over SSH)

  @MainActor static func remoteSQLiteChecks() async throws {
    var count = 0
    func check(_ condition: Bool, _ note: @autoclosure () -> String = "", line: Int = #line) {
      if !condition { print("FAIL line \(line): \(note())"); exit(1) }
      count += 1
    }
    func fails(_ work: () throws -> Any, _ text: String, line: Int = #line) {
      do { _ = try work(); check(false, "should fail with \(text)", line: line) }
      catch { check(error.localizedDescription.lowercased().contains(text.lowercased()), error.localizedDescription, line: line) }
    }
    // A folder whose name needs quoting in the shell.
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("wink-remote-sqlite \(UUID().uuidString)/it's here")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir.deletingLastPathComponent()) }
    let file = dir.appendingPathComponent("shop.db").path
    FileManager.default.createFile(atPath: file, contents: nil)
    func shell(_ path: String, readOnly: Bool = false) throws -> RemoteSQLiteClient {
      let transport = try ProcessTransport(executable: "/bin/sh", arguments: ["-c", RemoteSQLiteClient.command(path: path, readOnly: readOnly)])
      return try RemoteSQLiteClient(transport: transport, path: path, host: "this Mac", runOnHost: { command in
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = ["-c", command]
        try? p.run()
        p.waitUntilExit()
      })
    }
    /// sqlite3 shells still open on the test file.
    func leftover() -> Int {
      let p = Process(), out = Pipe()
      p.executableURL = URL(fileURLWithPath: "/usr/bin/pgrep")
      p.arguments = ["-f", "sqlite3 -safe -batch .*\(dir.lastPathComponent)"]
      p.standardOutput = out
      try? p.run(); p.waitUntilExit()
      return String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self).split(separator: "\n").count
    }

    let c = try shell(file)
    check(c.serverVersion.hasPrefix("3."), c.serverVersion)
    _ = try c.query("CREATE TABLE items (id INTEGER PRIMARY KEY, name TEXT NOT NULL, price REAL, data BLOB)")
    var r = try c.query("INSERT INTO items (name, price, data) VALUES (?, ?, X'00FF10')", params: ["it's\nline two; -- not a comment ?", 2.5])
    check(r.affected == 1 && r.insertID == 1, "\(r)")
    r = try c.query("INSERT INTO items (name, price) VALUES ('b', 3), ('é', NULL)")
    check(r.affected == 2 && r.insertID == 3, "\(r)")
    r = try c.query("SELECT id, name, price, data, NULL AS empty, 7 / 2.0 AS half, 9e999 AS big FROM items WHERE id = ?1", params: [1])
    let row = r.rows.first ?? []
    check(r.columns.map(\.name) == ["id", "name", "price", "data", "empty", "half", "big"], "\(r.columns)")
    check(r.columns.map(\.type) == ["INTEGER", "TEXT", "REAL", "BLOB", "", "REAL", "REAL"], "\(r.columns.map(\.type))")
    check(row.count == 7 && row[0] as? String == "1" && row[1] as? String == "it's\nline two; -- not a comment ?"
          && row[2] as? String == "2.5" && row[4] is NSNull && row[5] as? String == "3.5" && row[6] as? String == "inf", "\(row)")
    check((row[3] as? [String: Any])?["$b"] as? String == "AP8Q" && (row[3] as? [String: Any])?["n"] as? Int == 3, "blob: \(row[3])")
    r = try c.query("SELECT name FROM items WHERE id = 3")
    check(r.rows.first?.first as? String == "é", "\(r.rows)")
    // Empty results keep their columns; several statements return the last result.
    r = try c.query("SELECT id, name AS n, name AS n FROM items WHERE 0")
    check(r.columns.map(\.name) == ["id", "n", "n"] && r.rows.isEmpty, "\(r.columns)")
    r = try c.query("UPDATE items SET price = 1 WHERE id > 1; /* done */ SELECT count(*) FROM items WHERE price = 1; -- trailing")
    check(r.rows.first?.first as? String == "2", "\(r)")
    r = try c.query("SELECT id FROM items ORDER BY id", maxRows: 2)
    check(r.rows.count == 2 && r.truncated, "\(r)")
    r = try c.query("CREATE TRIGGER t AFTER INSERT ON items BEGIN UPDATE items SET price = 0 WHERE id = new.id; END; DROP TRIGGER t;")
    check(r.columns.isEmpty, "trigger body stays one statement")
    // Transactions span calls (one shell per session).
    _ = try c.query("BEGIN"); _ = try c.query("DELETE FROM items"); _ = try c.query("ROLLBACK")
    check(try c.query("SELECT count(*) FROM items").rows.first?.first as? String == "3")
    // An error message with an odd number of apostrophes still ends the statement.
    _ = try c.query("CREATE TRIGGER keep BEFORE DELETE ON items WHEN old.id = 1 BEGIN SELECT RAISE(ABORT, 'can''t delete item 1'); END")
    fails({ try c.query("DELETE FROM items WHERE id = 1") }, "can't delete item 1")
    check(try c.query("SELECT count(*) FROM items").rows.first?.first as? String == "3", "still usable after that error")
    _ = try c.query("DROP TRIGGER keep")

    // Errors, placeholders, and what the shell may not do.
    fails({ try c.query("SELEC 1") }, "syntax error")
    fails({ try c.query("INSERT INTO items (id, name) VALUES (1, 'x')") }, "UNIQUE constraint failed")
    fails({ try c.query("SELECT ?, '?'", params: []) }, "1 ? placeholders but 0 values")
    fails({ try c.query("SELECT ?; SELECT ?", params: [1]) }, "first statement")
    fails({ try c.query("SELECT 'unclosed") }, "incomplete")
    fails({ try c.query(".shell touch /tmp/wink-pwned") }, "dot commands")
    fails({ try c.query("-- comment\n.system touch /tmp/wink-pwned") }, "dot commands")
    fails({ try c.query("PRAGMA writable_schema = ON") }, "writable_schema")
    check(try c.query("SELECT 2").rows.first?.first as? String == "2", "still usable after refusals")
    let otherPath = dir.appendingPathComponent("other.db").path.replacingOccurrences(of: "'", with: "''")
    fails({ try c.query("ATTACH '\(otherPath)' AS other") }, "refused that and closed")
    check(!FileManager.default.fileExists(atPath: dir.appendingPathComponent("other.db").path))
    c.close()

    // Interrupt ends the shell quickly.
    let slow = try shell(file)
    let started = Date()
    DispatchQueue.global().asyncAfter(deadline: .now() + 0.4) { slow.interrupt() }
    do { _ = try slow.query("WITH RECURSIVE n(i) AS (SELECT 1 UNION ALL SELECT i + 1 FROM n) SELECT count(*) FROM n"); check(false) }
    catch { check(Date().timeIntervalSince(started) < 4, "interrupt took \(Date().timeIntervalSince(started))s") }
    try await Task.sleep(for: .milliseconds(500))
    check(leftover() == 0, "the stopped statement is still running")

    // Read-only and missing files.
    let ro = try shell(file, readOnly: true)
    fails({ try ro.query("DELETE FROM items") }, "readonly")
    ro.close()
    fails({ try shell(dir.appendingPathComponent("nope.db").path) }, "no SQLite database at")
    fails({ try shell("~/wink-missing-\(UUID().uuidString).db") }, "no SQLite database at ~/")

    // The bridge, over real SSH.
    if let ssh = ProcessInfo.processInfo.environment["WINK_TEST_SSH"] {
      let store = FileManager.default.temporaryDirectory.appendingPathComponent("wink-remote-sqlite-store-" + UUID().uuidString)
      try FileManager.default.createDirectory(at: store, withIntermediateDirectories: true)
      defer { try? FileManager.default.removeItem(at: store) }
      DatabaseWorkbench.storeOverride = store.appendingPathComponent("databases.json")
      var remote = DatabaseConnection()
      remote.id = "remote"; remote.owner = "org.example.dbcheck"; remote.kind = "sqlite"; remote.database = file; remote.ssh = ssh
      try JSONEncoder().encode([remote]).write(to: DatabaseWorkbench.storeOverride!)
      let db = DatabaseWorkbench(appName: "Checks", owner: "org.example.dbcheck")
      let opened = try await db.call("database.open", ["id": "remote"]) as! [String: Any]
      check(opened["database"] as? String == "main" && (opened["version"] as? String)?.hasPrefix("3.") == true, "\(opened)")
      var reply = try await db.call("database.query", ["sql": "SELECT name FROM items WHERE id = ?", "params": ["2"]]) as! [String: Any]
      check((reply["rows"] as? [[Any]])?.first?.first as? String == "b", "\(reply)")
      let exec = try await db.call("database.execute", ["statements": [["sql": "INSERT INTO items (name) VALUES (?)", "params": ["over ssh"]],
                                                                       ["sql": "UPDATE items SET price = ? WHERE id = ?", "params": [NSNull(), "1"]]]]) as! [String: Any]
      check(exec["affected"] as? [Int] == [1, 1] && exec["insertId"] as? String == "4", "\(exec)")
      do {
        _ = try await db.call("database.execute", ["statements": [["sql": "UPDATE items SET name = 'z'"], ["sql": "INSERT INTO items (id, name) VALUES (1, 'dup')"]]])
        check(false)
      } catch { check(error.localizedDescription.contains("Statement 2"), error.localizedDescription) }
      reply = try await db.call("database.query", ["sql": "SELECT count(*) FROM items WHERE name = 'z'"]) as! [String: Any]
      check((reply["rows"] as? [[Any]])?.first?.first as? String == "0", "rolled back: \(reply)")
      // Cancel ends the shell; the next query reconnects.
      let t0 = Date()
      async let long: Any = db.call("database.query", ["sql": "WITH RECURSIVE n(i) AS (SELECT 1 UNION ALL SELECT i + 1 FROM n) SELECT count(*) FROM n"])
      try await Task.sleep(for: .milliseconds(800))
      _ = try await db.call("database.cancel", [:])
      let stopped = try? await long
      check(stopped == nil && Date().timeIntervalSince(t0) < 6, "cancel took \(Date().timeIntervalSince(t0))s")
      try await Task.sleep(for: .milliseconds(800))
      check(leftover() == 0, "the cancelled statement is still running on the server")
      reply = try await db.call("database.query", ["sql": "SELECT count(*) FROM items"]) as! [String: Any]
      check(reply["reconnected"] as? Bool == true && (reply["rows"] as? [[Any]])?.first?.first as? String == "4", "\(reply)")
      do { _ = try await db.call("database.query", ["sql": "USE other"]); check(false) }
      catch { check(error.localizedDescription.contains("one database"), error.localizedDescription) }
      db.close()
      SSHTunnel.closeAll()
      print("PASS: SQLite over SSH through \(ssh)")
    }
    print("PASS: \(count) remote SQLite (sqlite3 shell) checks.")
  }

  // MARK: PostgreSQL

  @MainActor static func postgresChecks() async throws {
    guard let target = ProcessInfo.processInfo.environment["WINK_TEST_POSTGRES"] else {
      print("SKIP: PostgreSQL bridge checks (set WINK_TEST_POSTGRES=host:port)"); return
    }
    let parts = target.split(separator: ":")
    let host = String(parts[0]), port = Int(parts.count > 1 ? parts[1] : "5432")!
    let superuser = ProcessInfo.processInfo.environment["WINK_TEST_POSTGRES_USER"] ?? "postgres"
    var count = 0
    func check(_ condition: Bool, _ note: @autoclosure () -> String = "", line: Int = #line) {
      if !condition { print("FAIL line \(line): \(note())"); exit(1) }
      count += 1
    }
    func rows(_ reply: Any) -> [[Any]] { (reply as? [String: Any])?["rows"] as? [[Any]] ?? [] }
    func first(_ reply: Any) -> String? { rows(reply).first?.first as? String }
    func client(_ user: String, _ password: String, database: String = "shop", ssl: Bool = false) throws -> PostgresClient {
      try PostgresClient(transport: SocketTransport(host: host, port: port),
                         options: PostgresConnectOptions(host: host, user: user, password: password, database: database, ssl: ssl))
    }

    // Sign-in methods, TLS and quoting, on the client itself.
    let scram = try client("scramuser", "sc'r\\am pw")
    check(try scram.query("SELECT current_user").rows.first?.first as? String == "scramuser")
    let text = "it's a \\ test ? \u{1F600}"
    check(try scram.query(try scram.bind("SELECT ?::text, ?::int + 1, ? IS NULL", [text, NSNumber(value: 41), NSNull()])).rows.first?.map { "\($0)" } == [text, "42", "t"])
    check(try scram.bind("SELECT '?', \"?\", $$?$$, $q$ ? $q$, E'\\'?', ? -- ?\n /* ? /* ? */ */", ["x"])
          == "SELECT '?', \"?\", $$?$$, $q$ ? $q$, E'\\'?', 'x' -- ?\n /* ? /* ? */ */")
    scram.quit()
    let md5 = try client("md5user", "md5 pw")
    check(try md5.query("SELECT current_user").rows.first?.first as? String == "md5user")
    md5.quit()
    let tls = try client("scramuser", "sc'r\\am pw", ssl: true)
    check(try tls.query("SELECT ssl FROM pg_stat_ssl WHERE pid = pg_backend_pid()").rows.first?.first as? String == "t", "TLS")
    tls.quit()
    do { _ = try client("scramuser", "wrong"); check(false) }
    catch { check(error.localizedDescription.contains("password authentication failed") && error.localizedDescription.contains("28P01"), error.localizedDescription) }

    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("wink-pg-checks-" + UUID().uuidString)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    DatabaseWorkbench.storeOverride = dir.appendingPathComponent("databases.json")
    var direct = DatabaseConnection()
    direct.id = "pg"; direct.owner = "org.example.dbcheck"; direct.kind = "postgres"; direct.host = host; direct.port = port
    direct.user = superuser; direct.database = "shop"
    var readOnly = direct; readOnly.id = "pg-ro"; readOnly.readOnly = true
    var noDatabase = direct; noDatabase.id = "pg-nodb"; noDatabase.database = ""
    let encoder = JSONEncoder(); encoder.dateEncodingStrategy = .iso8601
    try encoder.encode([direct, readOnly, noDatabase]).write(to: DatabaseWorkbench.storeOverride!)
    let db = DatabaseWorkbench(appName: "Checks", owner: "org.example.dbcheck")

    let opened = try await db.call("database.open", ["id": "pg"]) as! [String: Any]
    check((opened["version"] as? String)?.isEmpty == false && opened["database"] as? String == "shop", "\(opened)")
    var r = try await db.call("database.query", ["sql": "SELECT email FROM customers WHERE name = ?", "params": ["Linus"]])
    check(first(r) == "linus@example.com", "\(r)")
    r = try await db.call("database.query", ["sql": "SELECT o.id, o.total, o.note, o.photo, c.name FROM orders o JOIN customers c ON c.id = o.customer_id ORDER BY o.id LIMIT 1"])
    let columns = (r as! [String: Any])["columns"] as! [[String: Any]]
    check(columns.map { $0["table"] as? String ?? "?" } == ["orders", "orders", "orders", "orders", "customers"], "\(columns)")
    check(columns.map { $0["type"] as? String ?? "?" } == ["INT8", "NUMERIC", "TEXT", "BYTEA", "TEXT"], "\(columns)")
    check(rows(r).first?.map { "\($0)" } == ["1", "120.50", "it's a \\ test", "\\xdeadbeef", "Linus"], "\(r)")
    r = try await db.call("database.query", ["sql": "SELECT 1 WHERE false"])
    check(rows(r).isEmpty && ((r as! [String: Any])["columns"] as! [Any]).count == 1)
    r = try await db.call("database.query", ["sql": "UPDATE tags SET color = color"])
    check((r as! [String: Any])["affected"] as? Int == 2, "\(r)")

    // Session state persists; several statements run in one call.
    _ = try await db.call("database.query", ["sql": "SET search_path TO reporting, public"])
    r = try await db.call("database.query", ["sql": "SELECT count(*) FROM daily"])
    check(first(r) == "1", "search_path kept: \(r)")
    _ = try await db.call("database.query", ["sql": "CREATE TEMP TABLE wink_tmp (id int PRIMARY KEY, v text); INSERT INTO wink_tmp VALUES (0, 'zero')"])

    // Transactions are all-or-nothing.
    let good: [[String: Any]] = [["sql": "INSERT INTO wink_tmp VALUES (?, ?)", "params": ["1", "a"]],
                                 ["sql": "INSERT INTO wink_tmp VALUES (?, ?)", "params": ["2", NSNull()]]]
    let exec = try await db.call("database.execute", ["statements": good]) as! [String: Any]
    check(exec["affected"] as? [Int] == [1, 1], "\(exec)")
    do {
      _ = try await db.call("database.execute", ["statements": [["sql": "UPDATE wink_tmp SET v = 'z' WHERE id = 1"], ["sql": "INSERT INTO wink_tmp VALUES (1, 'dup')"]]])
      check(false, "duplicate key should fail")
    } catch { check(error.localizedDescription.contains("Statement 2") && error.localizedDescription.contains("23505"), error.localizedDescription) }
    r = try await db.call("database.query", ["sql": "SELECT v FROM wink_tmp WHERE id > 0 ORDER BY id"])
    check(first(r) == "a" && rows(r).last?.first is NSNull, "rolled back: \(r)")
    do { _ = try await db.call("database.query", ["sql": "SELEC 1"]); check(false) }
    catch { check(error.localizedDescription.contains("syntax error") && error.localizedDescription.contains("42601"), error.localizedDescription) }

    // USE opens another database, and is remembered for reconnects.
    r = try await db.call("database.query", ["sql": "USE \"analytics\""])
    var status = try await db.call("database.status", [:]) as! [String: Any]
    check(status["database"] as? String == "analytics", "\(status)")
    r = try await db.call("database.query", ["sql": "SELECT current_database()"])
    check(first(r) == "analytics", "\(r)")
    do { _ = try await db.call("database.query", ["sql": "USE nope_missing"]); check(false) }
    catch { check(error.localizedDescription.contains("3D000"), error.localizedDescription) }
    r = try await db.call("database.query", ["sql": "SELECT current_database()"])
    check(first(r) == "analytics", "kept after a failed USE: \(r)")

    // Cancel stops a long statement on the server, and the session continues.
    let started = Date()
    async let slow: Any = db.call("database.query", ["sql": "SELECT pg_sleep(20)"])
    try await Task.sleep(for: .milliseconds(600))
    _ = try await db.call("database.cancel", [:])
    var cancelError = ""
    do { _ = try await slow } catch { cancelError = error.localizedDescription }
    check(Date().timeIntervalSince(started) < 8 && cancelError.contains("57014"), "cancel: \(cancelError) after \(Date().timeIntervalSince(started))s")
    r = try await db.call("database.query", ["sql": "SELECT current_database()"])
    check(first(r) == "analytics", "session kept after cancel: \(r)")

    // A session the server drops is replaced on the next query, in the same database.
    let pid = first(try await db.call("database.query", ["sql": "SELECT pg_backend_pid()"]))!
    let admin = try client(superuser, "", database: "postgres")
    _ = try admin.query("SELECT pg_terminate_backend(\(pid))")
    admin.quit()
    try await Task.sleep(for: .milliseconds(200))
    do { _ = try await db.call("database.query", ["sql": "SELECT 1"]); check(false, "query on a terminated session") }
    catch { check(error.localizedDescription.contains("reconnects") || error.localizedDescription.contains("57P01"), error.localizedDescription) }
    r = try await db.call("database.query", ["sql": "SELECT current_database()"])
    if (r as! [String: Any])["reconnected"] == nil { r = try await db.call("database.query", ["sql": "SELECT current_database()"]) }
    check(first(r) == "analytics", "\(r)")
    status = try await db.call("database.status", [:]) as! [String: Any]
    check(status["database"] as? String == "analytics", "\(status)")

    // Read-only connections block writes and attempts to lift it.
    _ = try await db.call("database.open", ["id": "pg-ro"])
    for sql in ["UPDATE tags SET color = color", "SET SESSION CHARACTERISTICS AS TRANSACTION READ WRITE", "BEGIN READ WRITE",
                "RESET ALL", "SELECT set_config('default_transaction_read_only', 'off', false)", "SET default_transaction_read_only = off"] {
      do { _ = try await db.call("database.query", ["sql": sql]); check(false, sql) }
      catch { check(error.localizedDescription.lowercased().contains("read-only"), "\(sql): \(error.localizedDescription)") }
    }
    r = try await db.call("database.query", ["sql": "SELECT count(*) FROM tags"])
    check(first(r) == "2")

    // No database: the user's own, else postgres.
    let fallback = try await db.call("database.open", ["id": "pg-nodb"]) as! [String: Any]
    check(["postgres", superuser].contains(fallback["database"] as? String ?? ""), "\(fallback)")
    db.close()
    print("PASS: \(count) PostgreSQL bridge checks against \(target).")
  }
}
