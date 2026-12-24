<?php
declare(strict_types=1);

final class Db
{
    private const SCHEMA = <<<'SQL'
        CREATE TABLE meta (key TEXT PRIMARY KEY, value TEXT NOT NULL) WITHOUT ROWID;
        CREATE TABLE items (
            id TEXT PRIMARY KEY,
            kind TEXT NOT NULL,
            data TEXT NOT NULL,          -- current field values, JSON
            stamps TEXT NOT NULL,        -- field => ms timestamp of its last write, JSON
            seq INTEGER NOT NULL,        -- position in the change feed
            open INTEGER NOT NULL,       -- 0 when completed or canceled
            state INTEGER NOT NULL       -- 0 live, 1 in trash, 2 permanently deleted
        );
        CREATE UNIQUE INDEX items_seq ON items(seq);
        CREATE INDEX items_live ON items(state, open, kind);
        CREATE TABLE tokens (
            id INTEGER PRIMARY KEY,
            hash TEXT NOT NULL UNIQUE,
            type TEXT NOT NULL,          -- device | personal | access | refresh
            name TEXT NOT NULL,
            scopes TEXT NOT NULL,
            grant_id TEXT,               -- links the access and refresh tokens of one OAuth connection
            client_id TEXT,
            resource TEXT,
            created INTEGER NOT NULL,
            last_used INTEGER,
            expires INTEGER,
            rotated INTEGER
        );
        CREATE INDEX tokens_grant ON tokens(grant_id);
        CREATE TABLE oauth_clients (
            id TEXT PRIMARY KEY,
            name TEXT NOT NULL,
            redirect_uris TEXT NOT NULL,
            created INTEGER NOT NULL
        );
        CREATE TABLE oauth_codes (
            hash TEXT PRIMARY KEY,
            client_id TEXT NOT NULL,
            client_name TEXT NOT NULL,
            redirect_uri TEXT NOT NULL,
            challenge TEXT NOT NULL,
            scopes TEXT NOT NULL,
            resource TEXT NOT NULL,
            expires INTEGER NOT NULL,
            used_grant TEXT
        );
        CREATE TABLE throttle (bucket TEXT PRIMARY KEY, count INTEGER NOT NULL, resets INTEGER NOT NULL);
        SQL;

    public PDO $pdo;

    public function __construct(string $dir)
    {
        if (!is_dir($dir) && !mkdir($dir, 0700, true)) {
            throw new RuntimeException("Cannot create the data directory $dir");
        }
        $this->pdo = new PDO("sqlite:$dir/whatnext.sqlite", null, null, [
            PDO::ATTR_ERRMODE => PDO::ERRMODE_EXCEPTION,
            PDO::ATTR_DEFAULT_FETCH_MODE => PDO::FETCH_ASSOC,
        ]);
        $this->pdo->exec('PRAGMA busy_timeout = 5000; PRAGMA journal_mode = WAL; PRAGMA synchronous = NORMAL;');
        if ((int) $this->value('PRAGMA user_version') < 1) {
            $this->transaction(function () {
                if ((int) $this->value('PRAGMA user_version') < 1) {
                    $this->pdo->exec(self::SCHEMA . 'PRAGMA user_version = 1;');
                    $this->setMeta('seq', '0');
                    $this->setMeta('epoch', bin2hex(random_bytes(8)));
                }
            });
        }
    }

    public function run(string $sql, array $params = []): PDOStatement
    {
        $statement = $this->pdo->prepare($sql);
        $statement->execute($params);
        return $statement;
    }

    public function row(string $sql, array $params = []): ?array
    {
        return $this->run($sql, $params)->fetch() ?: null;
    }

    public function value(string $sql, array $params = []): mixed
    {
        $value = $this->run($sql, $params)->fetchColumn();
        return $value === false ? null : $value;
    }

    /** Takes the write lock up front, so everything read inside stays true until commit. */
    public function transaction(callable $work): mixed
    {
        static $depth = 0;
        if ($depth > 0) {
            return $work();
        }
        $this->pdo->exec('BEGIN IMMEDIATE');
        $depth++;
        try {
            $result = $work();
            $this->pdo->exec('COMMIT');
            return $result;
        } catch (Throwable $e) {
            $this->pdo->exec('ROLLBACK');
            throw $e;
        } finally {
            $depth--;
        }
    }

    public function meta(string $key): ?string
    {
        return $this->value('SELECT value FROM meta WHERE key = ?', [$key]);
    }

    public function setMeta(string $key, string $value): void
    {
        $this->run('INSERT INTO meta VALUES (?, ?) ON CONFLICT(key) DO UPDATE SET value = excluded.value', [$key, $value]);
    }
}
