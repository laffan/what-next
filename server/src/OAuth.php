<?php
declare(strict_types=1);

/**
 * A single-user OAuth 2.1 authorization server, which is how Claude, ChatGPT and Gemini sign in to MCP servers.
 *
 * Authorization code with PKCE S256 only, public clients only. Clients identify themselves with a metadata
 * document URL (CIMD) or register themselves (DCR). Neither grants anything: access needs the owner password.
 */
final class OAuth
{
    private const CODE_LIFETIME = 300;

    public function __construct(private Db $db, private Auth $auth, private array $config)
    {
    }

    private function resource(): string
    {
        return $this->config['base_url'] . '/mcp';
    }

    public function protectedResourceMetadata(): array
    {
        return [
            'resource' => $this->resource(),
            'authorization_servers' => [$this->config['base_url']],
            'scopes_supported' => array_keys(Auth::SCOPES),
            'bearer_methods_supported' => ['header'],
            'resource_name' => 'What Next',
        ];
    }

    public function serverMetadata(): array
    {
        $base = $this->config['base_url'];
        return [
            'issuer' => $base,
            'authorization_endpoint' => "$base/oauth/authorize",
            'token_endpoint' => "$base/oauth/token",
            'registration_endpoint' => "$base/oauth/register",
            'revocation_endpoint' => "$base/oauth/revoke",
            'response_types_supported' => ['code'],
            'response_modes_supported' => ['query'],
            'grant_types_supported' => ['authorization_code', 'refresh_token'],
            'code_challenge_methods_supported' => ['S256'],
            'token_endpoint_auth_methods_supported' => ['none'],
            'scopes_supported' => [...array_keys(Auth::SCOPES), 'offline_access'],
            'client_id_metadata_document_supported' => true,
            'authorization_response_iss_parameter_supported' => true,
        ];
    }

    public function register(Request $request): void
    {
        $this->auth->throttle('register:' . $request->ip(), 30, 3600);
        $input = $request->json();
        $uris = $input['redirect_uris'] ?? null;
        if (!is_array($uris) || !$uris || count($uris) > 10 || array_filter($uris, fn ($u) => !self::isRedirectUri($u))) {
            Response::json(['error' => 'invalid_redirect_uri', 'error_description' => 'Redirect URIs must be https, or http on localhost.'], 400);
            return;
        }
        if (!in_array($input['token_endpoint_auth_method'] ?? 'none', ['none', 'client_secret_post', 'client_secret_basic'], true)) {
            Response::json(['error' => 'invalid_client_metadata', 'error_description' => 'Use token_endpoint_auth_method "none".'], 400);
            return;
        }
        // Registration is open to anyone, so drop registrations that never led to a connection.
        $this->db->run('DELETE FROM oauth_clients WHERE created < ? AND id NOT IN (SELECT client_id FROM tokens WHERE client_id IS NOT NULL)', [time() - 30 * 86400]);
        $id = 'wnc_' . bin2hex(random_bytes(16));
        $name = is_string($input['client_name'] ?? null) ? mb_substr(trim($input['client_name']), 0, 80) : '';
        $this->db->run('INSERT INTO oauth_clients VALUES (?, ?, ?, ?)', [$id, $name ?: 'Unnamed client', json_encode(array_values($uris)), time()]);
        Response::json([
            'client_id' => $id,
            'client_id_issued_at' => time(),
            'client_name' => $name ?: 'Unnamed client',
            'redirect_uris' => array_values($uris),
            'grant_types' => ['authorization_code', 'refresh_token'],
            'response_types' => ['code'],
            'token_endpoint_auth_method' => 'none',
        ], 201);
    }

    public function authorize(Request $request): void
    {
        $input = $request->method === 'POST' ? $_POST : $request->query;
        $param = fn (string $name) => is_string($input[$name] ?? null) ? $input[$name] : '';
        try {
            $client = $this->client($param('client_id'));
            $redirect = $param('redirect_uri');
            if (!self::matchesRedirect($redirect, $client['redirect_uris'])) {
                throw new HttpError(400, 'invalid_redirect_uri', 'This redirect address is not registered for the app asking to connect.');
            }
        } catch (HttpError $e) {
            // Never redirect to an address that has not been verified.
            $this->page('Cannot connect', '<p>' . self::esc($e->getMessage()) . '</p>', $e->status);
            return;
        }
        $fail = fn (string $error, string $why) => $this->redirect($redirect, ['error' => $error, 'error_description' => $why, 'state' => $param('state')]);
        if ($param('response_type') !== 'code') {
            $fail('unsupported_response_type', 'Only the authorization code flow is supported.');
            return;
        }
        if ($param('code_challenge_method') !== 'S256' || !preg_match('/^[A-Za-z0-9_-]{43}$/', $param('code_challenge'))) {
            $fail('invalid_request', 'PKCE with S256 is required.');
            return;
        }
        $resource = $param('resource') === '' ? $this->resource() : rtrim($param('resource'), '/');
        if ($resource !== $this->resource() && $resource !== $this->config['base_url']) {
            $fail('invalid_target', 'Unknown resource.');
            return;
        }
        $requested = array_intersect(explode(' ', $param('scope')), array_keys(Auth::SCOPES)) ?: array_keys(Auth::SCOPES);

        $error = '';
        if ($request->method === 'POST') {
            if (isset($_POST['deny'])) {
                $fail('access_denied', 'The owner declined.');
                return;
            }
            $chosen = array_values(array_intersect($requested, is_array($_POST['grant'] ?? null) ? $_POST['grant'] : []));
            if (!$this->auth->checkPassword($param('password'), $request->ip())) {
                $error = 'That password is not right.';
            } elseif (!$chosen) {
                $error = 'Choose at least one permission.';
            } else {
                $code = bin2hex(random_bytes(32));
                $this->db->run('DELETE FROM oauth_codes WHERE expires < ?', [time() - 3600]);
                $this->db->run('INSERT INTO oauth_codes VALUES (?, ?, ?, ?, ?, ?, ?, ?, NULL)', [
                    hash('sha256', $code), $param('client_id'), $client['name'], $redirect, $param('code_challenge'),
                    implode(' ', $chosen), $this->resource(), time() + self::CODE_LIFETIME,
                ]);
                $this->redirect($redirect, ['code' => $code, 'state' => $param('state')]);
                return;
            }
        }
        $this->consentPage($client['name'], $redirect, $requested, $input, $error);
    }

    public function token(Request $request): void
    {
        $param = fn (string $name) => is_string($_POST[$name] ?? null) ? $_POST[$name] : '';
        $fail = fn (string $error, string $why, int $status = 400) => Response::json(['error' => $error, 'error_description' => $why], $status);
        if ($param('grant_type') === 'refresh_token') {
            $pair = $this->auth->refresh($param('refresh_token'), $param('client_id'));
            $pair ? Response::json($pair) : $fail('invalid_grant', 'The refresh token is no longer valid.');
            return;
        }
        if ($param('grant_type') !== 'authorization_code') {
            $fail('unsupported_grant_type', 'Use authorization_code or refresh_token.');
            return;
        }
        $pair = $this->db->transaction(function () use ($param) {
            $row = $this->db->row('SELECT * FROM oauth_codes WHERE hash = ?', [hash('sha256', $param('code'))]);
            if (!$row) {
                return null;
            }
            if ($row['used_grant'] !== null) {
                $this->auth->revokeGrant($row['used_grant']); // A replayed code: someone else may have it.
                return null;
            }
            $challenge = rtrim(strtr(base64_encode(hash('sha256', $param('code_verifier'), true)), '+/', '-_'), '=');
            if ($row['expires'] <= time() || $row['client_id'] !== $param('client_id') || $row['redirect_uri'] !== $param('redirect_uri')
                || !hash_equals($row['challenge'], $challenge)) {
                return null;
            }
            $grant = bin2hex(random_bytes(16));
            $this->db->run('UPDATE oauth_codes SET used_grant = ? WHERE hash = ?', [$grant, $row['hash']]);
            return $this->auth->issuePair($grant, $row['client_id'], $row['client_name'], explode(' ', $row['scopes']), $row['resource']);
        });
        $pair ? Response::json($pair) : $fail('invalid_grant', 'The authorization code is not valid.');
    }

    public function revoke(): void
    {
        if (is_string($_POST['token'] ?? null)) {
            $this->auth->revoke($_POST['token']);
        }
        Response::json(new stdClass());
    }

    // MARK: Clients

    private function client(string $id): array
    {
        if (str_starts_with($id, 'https://')) {
            return $this->fetchClient($id);
        }
        $row = $this->db->row('SELECT * FROM oauth_clients WHERE id = ?', [$id]);
        if (!$row) {
            throw new HttpError(400, 'invalid_client', 'The app asking to connect is not registered here. Remove the connector and add it again.');
        }
        return ['name' => $row['name'], 'redirect_uris' => json_decode($row['redirect_uris'], true)];
    }

    /** Client ID Metadata Document: the client id is a URL describing the client. */
    private function fetchClient(string $url): array
    {
        $error = new HttpError(400, 'invalid_client', 'The description of the app asking to connect could not be read.');
        $parts = parse_url($url);
        $host = $parts['host'] ?? '';
        if (!$host || empty($parts['path']) || $parts['path'] === '/' || isset($parts['user']) || isset($parts['fragment']) || ($parts['port'] ?? 443) !== 443) {
            throw $error;
        }
        // Resolve once, refuse private addresses, and pin the answer, so this cannot be used to reach internal services.
        $address = null;
        foreach (gethostbynamel($host) ?: [] as $candidate) {
            if (!filter_var($candidate, FILTER_VALIDATE_IP, FILTER_FLAG_NO_PRIV_RANGE | FILTER_FLAG_NO_RES_RANGE)) {
                throw $error;
            }
            $address ??= $candidate;
        }
        if ($address === null) {
            throw $error;
        }
        $body = '';
        $curl = curl_init($url);
        curl_setopt_array($curl, [
            CURLOPT_RESOLVE => ["$host:443:$address"],
            CURLOPT_PROXY => '',
            CURLOPT_PROTOCOLS => CURLPROTO_HTTPS,
            CURLOPT_FOLLOWLOCATION => false,
            CURLOPT_TIMEOUT => 5,
            CURLOPT_HTTPHEADER => ['Accept: application/json'],
            CURLOPT_WRITEFUNCTION => function ($_, string $chunk) use (&$body) {
                $body .= $chunk;
                return strlen($body) > 65536 ? 0 : strlen($chunk);
            },
        ]);
        $ok = curl_exec($curl) && curl_getinfo($curl, CURLINFO_RESPONSE_CODE) === 200;
        $document = $ok ? json_decode($body, true) : null;
        $uris = $document['redirect_uris'] ?? null;
        if (!is_array($document) || ($document['client_id'] ?? null) !== $url || !is_array($uris) || array_filter($uris, fn ($u) => !self::isRedirectUri($u))) {
            throw $error;
        }
        $name = is_string($document['client_name'] ?? null) ? mb_substr($document['client_name'], 0, 80) : $host;
        return ['name' => $name, 'redirect_uris' => $uris];
    }

    private static function isRedirectUri(mixed $uri): bool
    {
        if (!is_string($uri) || preg_match('/[\s#\\\\]/', $uri)) {
            return false;
        }
        $parts = parse_url($uri);
        $scheme = $parts['scheme'] ?? '';
        return !empty($parts['host']) && !isset($parts['user'])
            && ($scheme === 'https' || ($scheme === 'http' && self::isLoopback($parts['host'])));
    }

    private static function isLoopback(string $host): bool
    {
        return in_array($host, ['localhost', '127.0.0.1', '[::1]'], true);
    }

    /** Exact match, except that a loopback address may use any port (RFC 8252). */
    public static function matchesRedirect(string $uri, array $registered): bool
    {
        if (!self::isRedirectUri($uri)) {
            return false;
        }
        $withoutPort = function (string $u): ?string {
            $p = parse_url($u);
            return ($p['scheme'] ?? '') === 'http' && self::isLoopback($p['host'] ?? '')
                ? $p['host'] . ($p['path'] ?? '/') . '?' . ($p['query'] ?? '')
                : null;
        };
        foreach ($registered as $candidate) {
            if ($candidate === $uri || ($withoutPort($uri) !== null && $withoutPort($uri) === $withoutPort($candidate))) {
                return true;
            }
        }
        return false;
    }

    // MARK: Pages

    private function redirect(string $to, array $params): void
    {
        $params = array_filter($params, fn ($v) => $v !== '') + ['iss' => $this->config['base_url']];
        Response::send('', 302, ['Location' => $to . (str_contains($to, '?') ? '&' : '?') . http_build_query($params, '', '&', PHP_QUERY_RFC3986)]);
    }

    private function consentPage(string $name, string $redirect, array $requested, array $input, string $error): void
    {
        $hidden = '';
        foreach (['client_id', 'redirect_uri', 'response_type', 'code_challenge', 'code_challenge_method', 'resource', 'scope', 'state'] as $key) {
            if (is_string($input[$key] ?? null)) {
                $hidden .= '<input type="hidden" name="' . $key . '" value="' . self::esc($input[$key]) . '">';
            }
        }
        $boxes = '';
        foreach ($requested as $scope) {
            $checked = is_array($input['grant'] ?? null) ? in_array($scope, $input['grant'], true) : $scope !== 'tasks.edit';
            $boxes .= '<label class="box"><input type="checkbox" name="grant[]" value="' . $scope . '"' . ($checked ? ' checked' : '') . '> ' . self::esc(Auth::SCOPES[$scope]) . '</label>';
        }
        $host = (string) parse_url($redirect, PHP_URL_HOST);
        $this->page(
            'Connect ' . $name,
            '<p>You will be sent back to <strong>' . self::esc($host) . '</strong>. Continue only if you started this from there.</p>'
            . ($error ? '<p class="error" role="alert">' . self::esc($error) . '</p>' : '')
            . '<form method="post" action="/oauth/authorize">' . $hidden . '<fieldset><legend>Allow it to</legend>' . $boxes . '</fieldset>'
            . '<label>Your What Next password<input type="password" name="password" autocomplete="current-password" autofocus></label>'
            . '<div class="buttons"><button>Allow</button><button name="deny" value="1" formnovalidate class="quiet">Cancel</button></div></form>',
            $error ? 400 : 200
        );
    }

    private function page(string $title, string $body, int $status = 200): void
    {
        $title = self::esc($title);
        // No form-action rule: browsers apply it to the redirect that follows, which would block the return to the agent.
        Response::send(<<<HTML
            <!doctype html><html lang="en"><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
            <title>$title · What Next</title>
            <style>
            :root{color-scheme:light dark;font:17px/1.5 system-ui,sans-serif}
            body{max-width:26rem;margin:12vh auto;padding:0 1.25rem}
            h1{font-size:1.5rem;line-height:1.25;overflow-wrap:anywhere}
            fieldset{border:1px solid #8886;border-radius:10px;padding:.5rem 1rem 1rem;margin:1.5rem 0}
            label{display:block}.box{padding:.35rem 0}
            input[type=password]{display:block;box-sizing:border-box;width:100%;font:inherit;padding:.6rem;margin-top:.35rem;border:1px solid #888;border-radius:8px}
            .buttons{display:flex;gap:.75rem;flex-direction:row-reverse;margin-top:1.5rem}
            button{font:inherit;padding:.55rem 1.4rem;border-radius:8px;border:0;background:#1a6fd6;color:#fff}
            button.quiet{background:none;color:inherit;border:1px solid #8888}
            .error{color:#c5221f;font-weight:600}
            @media(prefers-color-scheme:dark){.error{color:#ff8a80}}
            </style><h1>$title</h1>$body</html>
            HTML, $status, [
            'Content-Type' => 'text/html; charset=utf-8',
            'Content-Security-Policy' => "default-src 'none'; style-src 'unsafe-inline'; frame-ancestors 'none'; base-uri 'none'",
            'Referrer-Policy' => 'no-referrer',
        ]);
    }

    private static function esc(string $text): string
    {
        return htmlspecialchars($text, ENT_QUOTES | ENT_SUBSTITUTE, 'UTF-8');
    }
}
