<?php
declare(strict_types=1);

/** Tokens, the owner password and rate limits. Only hashes of secrets are stored. */
final class Auth
{
    /** What an agent or tool can be allowed to do. Devices running the app hold "sync", which covers everything. */
    public const SCOPES = [
        'tasks.read' => 'Read your lists, to-dos and projects',
        'tasks.add' => 'Add to-dos and projects',
        'tasks.edit' => 'Change, complete and trash existing items',
    ];

    private const REFRESH_LIFETIME = 180 * 86400;
    private const ACCESS_LIFETIME = 3600;
    private const ROTATION_GRACE = 120;

    public function __construct(private Db $db)
    {
    }

    public function setPassword(string $password): void
    {
        if (strlen($password) < 12) {
            throw new InvalidArgumentException('Use at least 12 characters.');
        }
        $this->db->setMeta('password', password_hash($password, PASSWORD_DEFAULT));
    }

    public function checkPassword(string $password, string $ip): bool
    {
        $this->throttle("password:$ip", 10, 900);
        $hash = $this->db->meta('password');
        if ($hash === null) {
            throw new HttpError(503, 'not_set_up', 'No owner password is set. Run bin/whatnext password on the server.');
        }
        if (!password_verify($password, $hash)) {
            return false;
        }
        $this->db->run('DELETE FROM throttle WHERE bucket = ?', ["password:$ip"]);
        return true;
    }

    public function throttle(string $bucket, int $limit, int $seconds): void
    {
        $now = time();
        $this->db->run('DELETE FROM throttle WHERE resets <= ?', [$now]);
        $count = (int) $this->db->value(
            'INSERT INTO throttle VALUES (?, 1, ?) ON CONFLICT(bucket) DO UPDATE SET count = count + 1 RETURNING count',
            [$bucket, $now + $seconds]
        );
        if ($count > $limit) {
            throw new HttpError(429, 'too_many_attempts', 'Too many attempts. Wait a few minutes.', ['Retry-After' => (string) $seconds]);
        }
    }

    public function issue(string $type, string $name, array $scopes, array $extra = []): string
    {
        $prefix = ['device' => 'wnd_', 'personal' => 'wnp_', 'access' => 'wna_', 'refresh' => 'wnr_'][$type];
        $token = $prefix . rtrim(strtr(base64_encode(random_bytes(32)), '+/', '-_'), '=');
        $this->db->run(
            'INSERT INTO tokens (hash, type, name, scopes, grant_id, client_id, resource, created, expires) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)',
            [
                hash('sha256', $token), $type, mb_substr($name, 0, 100), implode(' ', $scopes), $extra['grant_id'] ?? null,
                $extra['client_id'] ?? null, $extra['resource'] ?? null, time(), $extra['expires'] ?? null,
            ]
        );
        return $token;
    }

    /** The token row, or null when it is missing, expired or not of an accepted type. */
    public function find(?string $token, array $types): ?array
    {
        if ($token === null) {
            return null;
        }
        $row = $this->db->row('SELECT * FROM tokens WHERE hash = ?', [hash('sha256', $token)]);
        if (!$row || !in_array($row['type'], $types, true) || ($row['expires'] !== null && $row['expires'] <= time())) {
            return null;
        }
        if ((int) $row['last_used'] < time() - 300) {
            $this->db->run('UPDATE tokens SET last_used = ? WHERE id = ?', [time(), $row['id']]);
        }
        $row['scopes'] = array_values(array_filter(explode(' ', $row['scopes'])));
        return $row;
    }

    public static function allows(array $token, string $scope): bool
    {
        return in_array('sync', $token['scopes'], true) || in_array($scope, $token['scopes'], true);
    }

    /** An access and refresh token pair for one connection. */
    public function issuePair(string $grant, string $clientId, string $name, array $scopes, string $resource): array
    {
        $extra = ['grant_id' => $grant, 'client_id' => $clientId, 'resource' => $resource];
        return [
            'access_token' => $this->issue('access', $name, $scopes, $extra + ['expires' => time() + self::ACCESS_LIFETIME]),
            'token_type' => 'Bearer',
            'expires_in' => self::ACCESS_LIFETIME,
            'refresh_token' => $this->issue('refresh', $name, $scopes, $extra + ['expires' => time() + self::REFRESH_LIFETIME]),
            'scope' => implode(' ', $scopes),
        ];
    }

    public function refresh(string $token, string $clientId): ?array
    {
        // Commit the outcome before reporting it: a revocation must survive the error response.
        return $this->db->transaction(function () use ($token, $clientId) {
            $row = $this->find($token, ['refresh']);
            if (!$row || !hash_equals((string) $row['client_id'], $clientId)) {
                return null;
            }
            // A client that never received the rotated token may retry briefly. Later reuse means the token leaked.
            if ($row['rotated'] !== null && $row['rotated'] < time() - self::ROTATION_GRACE) {
                $this->revokeGrant($row['grant_id']);
                return null;
            }
            $this->db->run('UPDATE tokens SET rotated = COALESCE(rotated, ?) WHERE id = ?', [time(), $row['id']]);
            $this->db->run("DELETE FROM tokens WHERE (type = 'access' AND expires < ?) OR rotated < ?", [time(), time() - 7 * 86400]);
            return $this->issuePair($row['grant_id'], $clientId, $row['name'], $row['scopes'], $row['resource']);
        });
    }

    public function revokeGrant(string $grant): void
    {
        $this->db->run('DELETE FROM tokens WHERE grant_id = ?', [$grant]);
    }

    public function revoke(string $token): void
    {
        $row = $this->db->row('SELECT id, grant_id FROM tokens WHERE hash = ?', [hash('sha256', $token)]);
        if ($row) {
            $row['grant_id'] ? $this->revokeGrant($row['grant_id']) : $this->db->run('DELETE FROM tokens WHERE id = ?', [$row['id']]);
        }
    }

    /** One line per device, personal token and connected agent. */
    public function connections(): array
    {
        return $this->db->run(
            "SELECT MIN(id) AS id, type, name, MAX(scopes) AS scopes, MIN(created) AS created, MAX(last_used) AS last_used
             FROM (SELECT id, CASE WHEN grant_id IS NULL THEN type ELSE 'agent' END AS type, name, scopes, created, last_used,
                          COALESCE(grant_id, id) AS connection FROM tokens WHERE expires IS NULL OR expires > ?)
             GROUP BY connection ORDER BY created",
            [time()]
        )->fetchAll();
    }

    public function revokeConnection(int $id): bool
    {
        $row = $this->db->row('SELECT id, grant_id FROM tokens WHERE id = ?', [$id]);
        if (!$row) {
            return false;
        }
        $row['grant_id'] ? $this->revokeGrant($row['grant_id']) : $this->db->run('DELETE FROM tokens WHERE id = ?', [$id]);
        return true;
    }
}
