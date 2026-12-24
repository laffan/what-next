<?php
declare(strict_types=1);

require_once dirname(__DIR__) . '/src/bootstrap.php';

ini_set('display_errors', '0');
$request = Request::current();

try {
    $config = wn_config();
    $db = new Db($config['data_dir']);
    $store = new Store($db);
    $auth = new Auth($db);
    $oauth = new OAuth($db, $auth, $config);
    $path = '/' . trim($request->path, '/');
    $isApi = $path === '/api/v1' || str_starts_with($path, '/api/v1/');

    if ($isApi || str_starts_with($path, '/.well-known/') || in_array($path, ['/oauth/token', '/oauth/register'], true)) {
        // Safe for any origin: these endpoints use bearer tokens and never cookies.
        header('Access-Control-Allow-Origin: *');
        if ($request->method === 'OPTIONS') {
            header('Access-Control-Allow-Methods: GET, POST, PATCH, DELETE');
            header('Access-Control-Allow-Headers: Authorization, Content-Type, X-Api-Key, MCP-Protocol-Version');
            header('Access-Control-Max-Age: 86400');
            Response::send('', 204, []);
            return;
        }
    }

    $route = "{$request->method} $path";
    match (true) {
        $isApi => (new Api($db, $store, $auth))->handle($request, trim(substr($path, 7), '/')),
        $path === '/mcp' => (new Mcp($store, $auth, $config))->handle($request),
        in_array($route, ['GET /.well-known/oauth-protected-resource', 'GET /.well-known/oauth-protected-resource/mcp'], true)
            => Response::json($oauth->protectedResourceMetadata()),
        in_array($route, ['GET /.well-known/oauth-authorization-server', 'GET /.well-known/openid-configuration'], true)
            => Response::json($oauth->serverMetadata()),
        $path === '/oauth/authorize' && in_array($request->method, ['GET', 'POST'], true) => $oauth->authorize($request),
        $route === 'POST /oauth/token' => $oauth->token($request),
        $route === 'POST /oauth/register' => $oauth->register($request),
        $route === 'POST /oauth/revoke' => $oauth->revoke(),
        $route === 'GET /' => Response::text("What Next is running.\n"),
        default => throw new HttpError(404, 'not_found', 'Nothing here.'),
    };
} catch (HttpError $e) {
    Response::json(['error' => ['code' => $e->errorCode, 'message' => $e->getMessage()]], $e->status, $e->headers);
} catch (Throwable $e) {
    error_log('What Next: ' . $e);
    Response::json(['error' => ['code' => 'server_error', 'message' => 'Something went wrong on the server. Its error log has the details.']], 500);
}
