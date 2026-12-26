<?php
// Runs the server for real on a spare port with a throwaway database: php tests/run.php
declare(strict_types=1);

$root = dirname(__DIR__);
$temp = sys_get_temp_dir() . '/whatnext-test-' . bin2hex(random_bytes(4));
mkdir($temp);
$external = getenv('WHATNEXT_TEST_URL'); // Point at an Apache install to run the same checks there.
$base = $external ?: 'http://127.0.0.1:' . random_int(20000, 40000);
$configFile = getenv('WHATNEXT_CONFIG') ?: "$temp/config.php";
if (!$external) {
    file_put_contents($configFile, '<?php return ' . var_export(['base_url' => $base, 'timezone' => 'UTC', 'data_dir' => "$temp/data"], true) . ';');
    putenv("WHATNEXT_CONFIG=$configFile");
}
require "$root/src/bootstrap.php";

$checks = 0;
$failures = 0;
function check(string $name, mixed $actual, mixed $expected = true): void
{
    global $checks, $failures;
    $checks++;
    if ($actual !== $expected) {
        $failures++;
        echo "FAIL $name\n  expected ", json_encode($expected), "\n  actual   ", json_encode($actual), "\n";
    }
}
/** @return array{status: int, headers: array<string, string>, body: mixed, raw: string} */
function http(string $method, string $path, mixed $body = null, array $headers = []): array
{
    global $base;
    $responseHeaders = [];
    $curl = curl_init(str_starts_with($path, 'http') ? $path : $base . $path);
    $isForm = in_array('Content-Type: application/x-www-form-urlencoded', $headers, true);
    if (is_array($body)) {
        $body = $isForm ? http_build_query($body) : json_encode($body);
        $headers = $isForm ? $headers : ['Content-Type: application/json', ...$headers];
    }
    curl_setopt_array($curl, [
        CURLOPT_CUSTOMREQUEST => $method, CURLOPT_RETURNTRANSFER => true, CURLOPT_HTTPHEADER => $headers, CURLOPT_PROXY => '', CURLOPT_TIMEOUT => 20,
        CURLOPT_HEADERFUNCTION => function ($_, $line) use (&$responseHeaders) {
            [$k, $v] = explode(':', $line, 2) + [1 => ''];
            $responseHeaders[strtolower($k)] = trim($v);
            return strlen($line);
        },
    ] + ($body === null ? [] : [CURLOPT_POSTFIELDS => $body]));
    $raw = (string) curl_exec($curl);
    return ['status' => curl_getinfo($curl, CURLINFO_RESPONSE_CODE), 'headers' => $responseHeaders, 'body' => json_decode($raw, true), 'raw' => $raw];
}
function form(string $path, array $fields): array
{
    return http('POST', $path, $fields, ['Content-Type: application/x-www-form-urlencoded']);
}
function cli(string $arguments, string $input = ''): string
{
    global $root;
    return trim((string) shell_exec('printf %s ' . escapeshellarg($input) . " | $root/bin/whatnext $arguments 2>&1"));
}

if (!$external) {
    $server = proc_open(['php', '-S', substr($base, 7), "$root/public/index.php"], [1 => ['file', '/dev/null', 'w'], 2 => ['file', "$temp/log", 'w']], $pipes);
    register_shutdown_function(function () use ($server, $temp) {
        proc_terminate($server);
        shell_exec('rm -rf ' . escapeshellarg($temp));
    });
    for ($i = 0; $i < 100 && !@fsockopen('127.0.0.1', (int) parse_url($base, PHP_URL_PORT)); $i++) {
        usleep(50000);
    }
}

// Recurrence and list rules, shared with the Swift tests.
foreach (json_decode(file_get_contents("$root/../shared/fixtures/recurrence.json"), true) as $case) {
    check("recurrence: {$case['name']}", Recurrence::next($case['rule'], $case['anchor'], $case['completed']), $case['next']);
}
$fixture = json_decode(file_get_contents("$root/../shared/fixtures/lists.json"), true);
$fixtureStore = new Store(new Db("$temp/lists"));
foreach ($fixture['items'] as $item) {
    $fixtureStore->put($item['kind'], $item['id'], $item['fields']);
}
$lists = new Tasks($fixtureStore, null, $fixture['today']);
foreach ($fixture['expected'] as $list => $expected) {
    check("list: $list", array_column($lists->items($list), 'id'), $expected);
}

// Setup and sign-in
$password = 'correct horse battery';
check('password set', cli('password', "$password\n"), 'Password saved.');
check('short password refused', cli('password', "short\n"), 'Use at least 12 characters.');
check('server answers', http('GET', '/')['status'], 200);
check('no token', http('GET', '/api/v1/overview')['status'], 401);
check('wrong password', http('POST', '/api/v1/login', ['password' => 'nope'])['status'], 401);
$login = fn (string $name) => ['Authorization: Bearer ' . http('POST', '/api/v1/login', ['password' => $password, 'device' => $name])['body']['token']];
$phone = $login('Phone');
$mac = $login('Mac');

// Sync: field-level merge, last write wins per field
$now = wn_now_ms();
$change = fn (string $id, string $kind, array $fields, int $at) => ['id' => $id, 'kind' => $kind, 'fields' => $fields, 'stamps' => array_map(fn () => $at, $fields)];
$sync = fn (array $as, int $cursor, array $changes = [], ?string $epoch = null) => http('POST', '/api/v1/sync', ['cursor' => $cursor, 'changes' => $changes, 'epoch' => $epoch], $as);
$a = 'aaaaaaaa-0000-4000-8000-000000000001';
$first = $sync($phone, 0, [$change($a, 'todo', ['title' => 'Milk', 'notes' => '', 'position' => 1.5], $now - 1000)]);
check('sync accepted', $first['status'], 200);
check('fractional position kept', $first['body']['items'][0]['fields']['position'], 1.5);
$cursor = $first['body']['cursor'];
check('nothing new', $sync($phone, $cursor)['body']['items'], []);
$sync($phone, $cursor, [$change($a, 'todo', ['title' => 'Oat milk'], $now - 500)]);
$sync($mac, 0, [$change($a, 'todo', ['title' => 'Stale', 'deadline' => '2027-01-31'], $now - 800)]);
$merged = $sync($mac, 0)['body']['items'][0]['fields'];
check('newer title wins', $merged['title'], 'Oat milk');
check('other field kept', $merged['deadline'], '2027-01-31');
$future = $sync($phone, $cursor, [$change($a, 'todo', ['title' => 'From the future'], $now + 86400000 * 365)])['body']['items'][0];
check('future clock pulled back', $future['stamps']['title'] < $now + 60000);
$bad = $sync($phone, 0, [$change('bbbbbbbb', 'todo', ['deadline' => 'soon'], $now), $change('cccccccc', 'todo', ['title' => 'Good', 'futureField' => ['x' => 1]], $now), ['junk' => 1], 'junk'])['body'];
check('bad changes reported', array_column($bad['rejected'], 'id'), ['bbbbbbbb', null, null]);
check('unknown fields survive', array_values(array_filter($bad['items'], fn ($i) => $i['id'] === 'cccccccc'))[0]['fields']['futureField'], ['x' => 1]);
check('kind cannot change', count($sync($phone, 0, [$change($a, 'area', ['title' => 'x'], $now)])['body']['rejected']), 1);
check('foreign epoch', $sync($phone, 0, [], 'other')['status'], 409);
check('cursor beyond history', $sync($phone, 999999)['status'], 409);
$sync($phone, 0, [$change($a, 'todo', ['deleted' => true], wn_now_ms())]);
$tombstone = array_values(array_filter($sync($mac, 0)['body']['items'], fn ($i) => $i['id'] === $a))[0];
check('tombstone keeps no content', $tombstone['fields'], ['deleted' => true]);
$bulk = [];
for ($i = 0; $i < 620; $i++) {
    $bulk[] = $change(sprintf('bulk-%06d', $i), 'todo', ['title' => "Bulk $i", 'status' => 'completed', 'completed' => $i], $now);
}
$cursor = 0;
$seen = [];
$result = $sync($phone, 0, $bulk)['body'];
for ($round = 0; $round < 5; $round++) {
    $seen = [...$seen, ...array_column($result['items'], 'id')];
    if (!$result['more']) {
        break;
    }
    $result = $sync($phone, $result['cursor'])['body'];
}
check('paging returns everything once', [count($seen) > 620, count($seen)], [true, count(array_unique($seen))]);

// REST
$tool = ['Authorization: Bearer ' . strtok(cli('token Kindlebrain read,add'), "\n")];
$editor = ['Authorization: Bearer ' . strtok(cli('token Editor read,add,edit'), "\n")];
check('tool cannot sync', http('POST', '/api/v1/sync', ['cursor' => 0, 'changes' => []], $tool)['status'], 403);
$tag = http('POST', '/api/v1/tags', ['title' => 'Errand'], $tool);
check('tag created', $tag['status'], 201);
http('POST', '/api/v1/tags', ['title' => 'Shop', 'parent' => 'errand'], $tool);
http('POST', '/api/v1/areas', ['title' => 'Home'], $tool);
$project = http('POST', '/api/v1/projects', ['title' => 'Paint kitchen', 'area' => 'home', 'headings' => ['Prep', 'Paint'], 'todos' => ['Buy tape', ['title' => 'First coat', 'heading' => 'Paint', 'when' => 'someday']]], $tool);
check('project created', [$project['status'], array_column($project['body']['todos'], 'title'), $project['body']['todos'][1]['heading']['title']], [201, ['Buy tape', 'First coat'], 'Paint']);
$todo = http('POST', '/api/v1/todos', ['title' => "  Call\nBob ", 'when' => 'today', 'reminder' => '9:05', 'tags' => ['shop', 'nope'], 'checklist' => ['a', 'b'], 'id' => 'DDDDDDDD-0000-4000-8000-000000000001'], $tool);
check('todo created', [$todo['status'], $todo['body']['title'], $todo['body']['when'], $todo['body']['reminder'], $todo['body']['added_by'], count($todo['body']['checklist'])], [201, 'Call Bob', 'today', '09:05', 'Kindlebrain', 2]);
check('unknown tag warned', [$todo['body']['tags'], count($todo['body']['warnings'])], [['Shop'], 1]);
$again = http('POST', '/api/v1/todos', ['title' => 'Call Bob', 'id' => 'dddddddd-0000-4000-8000-000000000001'], $tool);
check('retry returns the same item', [$again['status'], $again['body']['id']], [200, $todo['body']['id']]);
check('plain text', http('POST', '/api/v1/todos', "Read chapter 3\nIt was good.", ['Content-Type: text/plain', ...$tool])['body']['notes'], 'It was good.');
check('today as text', http('GET', '/api/v1/lists/today?format=text', null, $tool)['raw'], "[ ] Call Bob (#Shop)\n");
check('parent tag finds child', array_column(http('GET', '/api/v1/todos?tag=errand', null, $tool)['body']['items'], 'title'), ['Call Bob']);
check('area includes its projects', count(http('GET', '/api/v1/todos?area=Home', null, $tool)['body']['items']), 2);
check('search', array_column(http('GET', '/api/v1/search?q=KITCHEN+paint', null, $tool)['body']['items'], 'title'), ['Paint kitchen']);
check('unknown project explained', str_contains(http('POST', '/api/v1/todos', ['title' => 'x', 'project' => 'Garden'], $tool)['body']['error']['message'], 'Paint kitchen'));
check('reminder needs a date', http('POST', '/api/v1/todos', ['title' => 'x', 'reminder' => '10:00'], $tool)['status'], 400);
check('edit needs permission', http('PATCH', '/api/v1/todos/' . $todo['body']['id'], ['title' => 'y'], $tool)['status'], 403);
$moved = http('PATCH', '/api/v1/todos/' . $todo['body']['id'], ['project' => 'Paint kitchen', 'append_notes' => 'Ask about colour', 'deadline' => '2030-01-01', 'when' => 'someday', 'checklist' => ['b', 'c']], $editor)['body'];
check('edited', [$moved['project']['title'], $moved['notes'], $moved['when'], $moved['reminder'], array_column($moved['checklist'], 'title')], ['Paint kitchen', 'Ask about colour', 'someday', null, ['b', 'c']]);
foreach (['One', 'Two'] as $title) {
    http('POST', '/api/v1/todos', ['title' => $title], $tool);
    http('POST', '/api/v1/todos', ['title' => "$title today", 'when' => 'today', 'project' => 'Paint kitchen'], $tool);
}
$titles = fn (string $path) => array_column(http('GET', "/api/v1/$path", null, $tool)['body']['items'], 'title');
check('new to-dos come first', [$titles('lists/inbox'), $titles('lists/today')], [['Two', 'One', 'Read chapter 3', 'Good'], ['Two today', 'One today']]);
check('a project keeps the order of its steps', array_slice($titles('todos?project=Paint+kitchen'), -2), ['One today', 'Two today']);
foreach ([...http('GET', '/api/v1/lists/today', null, $tool)['body']['items'], ...array_slice(http('GET', '/api/v1/lists/inbox', null, $tool)['body']['items'], 0, 2)] as $extra) {
    http('POST', "/api/v1/todos/{$extra['id']}/complete", null, $editor);
}
check('trash', http('DELETE', '/api/v1/todos/' . $todo['body']['id'], null, $editor)['body']['trashed']);
check('trash list', array_column(http('GET', '/api/v1/lists/trash', null, $tool)['body']['items'], 'title'), ['Call Bob']);
$today = date('Y-m-d');
$chore = http('POST', '/api/v1/todos', ['title' => 'Water plants', 'when' => 'today', 'deadline' => Recurrence::addDays($today, 1), 'repeat' => ['unit' => 'day', 'every' => 3], 'checklist' => ['Fern']], $editor)['body']['id'];
$upcoming = fn () => array_values(array_filter(http('GET', '/api/v1/lists/upcoming', null, $tool)['body']['items'], fn ($i) => $i['title'] === 'Water plants'));
http('POST', "/api/v1/todos/$chore/complete", null, $editor);
check('repeat makes the next one', array_map(fn ($i) => [$i['when'], $i['deadline'], $i['checklist'][0]['title']], $upcoming()), [[Recurrence::addDays($today, 3), Recurrence::addDays($today, 4), 'Fern']]);
http('POST', "/api/v1/todos/$chore/reopen", null, $editor);
check('reopening removes it', $upcoming(), []);
http('POST', "/api/v1/todos/$chore/complete", null, $editor);
check('completing again brings it back', count($upcoming()), 1);
http('POST', '/api/v1/projects/' . $project['body']['id'] . '/complete', null, $editor);
check('project completes its to-dos', count(http('GET', '/api/v1/todos', null, $tool)['body']['items']) > 0 && http('GET', '/api/v1/items/' . $project['body']['todos'][0]['id'], null, $tool)['body']['status'] === 'completed');

// OAuth, the way Claude, ChatGPT and Gemini do it
$denied = http('POST', '/mcp', ['jsonrpc' => '2.0', 'id' => 1, 'method' => 'initialize']);
preg_match('/resource_metadata="([^"]+)"/', $denied['headers']['www-authenticate'] ?? '', $m);
check('mcp needs sign-in', $denied['status'], 401);
$resource = http('GET', $m[1])['body'];
check('resource metadata', [$resource['resource'], $resource['authorization_servers']], ["$base/mcp", [$base]]);
$meta = http('GET', '/.well-known/oauth-authorization-server')['body'];
check('issuer', $meta['issuer'], $base);
$callback = 'https://claude.ai/api/mcp/auth_callback';
check('plain http callback refused', http('POST', $meta['registration_endpoint'], ['redirect_uris' => ['http://evil.example/cb']])['status'], 400);
$client = http('POST', $meta['registration_endpoint'], ['client_name' => 'Claude <b>', 'redirect_uris' => [$callback]])['body']['client_id'];
$verifier = rtrim(strtr(base64_encode(random_bytes(40)), '+/', '-_'), '=');
$ask = ['client_id' => $client, 'redirect_uri' => $callback, 'response_type' => 'code', 'code_challenge_method' => 'S256', 'state' => 'st&1',
    'code_challenge' => rtrim(strtr(base64_encode(hash('sha256', $verifier, true)), '+/', '-_'), '='), 'resource' => "$base/mcp", 'scope' => 'tasks.read tasks.add tasks.edit offline_access'];
$page = http('GET', '/oauth/authorize?' . http_build_query($ask));
check('consent page', [$page['status'], str_contains($page['raw'], 'Claude &lt;b&gt;'), str_contains($page['raw'], 'claude.ai'), substr_count($page['raw'], ' checked')], [200, true, true, 2]);
check('unregistered callback never redirected to', isset(http('GET', '/oauth/authorize?' . http_build_query(['redirect_uri' => 'https://evil.example/'] + $ask))['headers']['location']), false);
check('pkce required', str_contains(http('GET', '/oauth/authorize?' . http_build_query(['code_challenge' => ''] + $ask))['headers']['location'], 'error=invalid_request'));
check('wrong password shown', form('/oauth/authorize', $ask + ['password' => 'x', 'grant' => ['tasks.read']])['status'], 400);
$approve = function (array $grant) use ($ask, $password) {
    parse_str((string) parse_url(form('/oauth/authorize', $ask + ['password' => $password, 'grant' => $grant])['headers']['location'], PHP_URL_QUERY), $back);
    return $back;
};
$back = $approve(['tasks.read', 'tasks.add']);
check('state and issuer returned', [$back['state'], $back['iss']], ['st&1', $base]);
$exchange = ['grant_type' => 'authorization_code', 'code' => $back['code'], 'client_id' => $client, 'redirect_uri' => $callback, 'code_verifier' => $verifier];
check('wrong verifier', form('/oauth/token', ['code_verifier' => 'x'] + $exchange)['body']['error'], 'invalid_grant');
$tokens = form('/oauth/token', $exchange)['body'];
check('scopes as granted', $tokens['scope'], 'tasks.read tasks.add');
$fresh = form('/oauth/token', ['grant_type' => 'refresh_token', 'refresh_token' => $tokens['refresh_token'], 'client_id' => $client])['body'];
check('refresh rotates', $fresh['refresh_token'] !== $tokens['refresh_token'] && isset($fresh['access_token']));
check('refresh bound to client', form('/oauth/token', ['grant_type' => 'refresh_token', 'refresh_token' => $fresh['refresh_token'], 'client_id' => 'other'])['body']['error'], 'invalid_grant');
$agent = ['Authorization: Bearer ' . $fresh['access_token'], 'Accept: application/json, text/event-stream'];
check('agent token is only for mcp', http('GET', '/api/v1/overview', null, $agent)['status'], 401);
check('loopback port ignored', OAuth::matchesRedirect('http://localhost:3118/callback', ['http://localhost/callback']));
check('loopback path compared', OAuth::matchesRedirect('http://localhost:3118/other', ['http://localhost/callback']), false);
check('internal client documents refused', http('GET', '/oauth/authorize?' . http_build_query(['client_id' => 'https://localhost/client.json'] + $ask))['status'], 400);

// MCP, both generations
$rpc = fn (string $method, array $params = [], array $headers = [], ?array $as = null) => http('POST', '/mcp', ['jsonrpc' => '2.0', 'id' => 7, 'method' => $method, 'params' => $params ?: new stdClass()], [...($as ?? $agent), ...$headers]);
$init = $rpc('initialize', ['protocolVersion' => '2025-06-18', 'capabilities' => new stdClass(), 'clientInfo' => ['name' => 't', 'version' => '1']]);
check('legacy handshake', $init['body']['result']['protocolVersion'], '2025-06-18');
check('notification', http('POST', '/mcp', ['jsonrpc' => '2.0', 'method' => 'notifications/initialized'], $agent)['status'], 202);
check('get refused', http('GET', '/mcp', null, $agent)['status'], 405);
check('foreign origin refused', $rpc('ping', [], ['Origin: https://evil.example'])['status'], 403);
$names = array_column($rpc('tools/list')['body']['result']['tools'], 'name');
check('only permitted tools listed', $names, ['get_overview', 'list_todos', 'search_todos', 'get_item', 'add_todo', 'add_project']);
$modern = function (string $method, array $params = [], array $override = []) use ($rpc) {
    $headers = array_filter($override + ['MCP-Protocol-Version' => '2026-07-28', 'Mcp-Method' => $method, 'Mcp-Name' => $params['name'] ?? null]);
    return $rpc($method, $params + ['_meta' => ['io.modelcontextprotocol/protocolVersion' => $headers['MCP-Protocol-Version'] ?? '2026-07-28']], array_map(fn ($k, $v) => "$k: $v", array_keys($headers), $headers));
};
$discover = $modern('server/discover')['body']['result'];
check('discover', [$discover['supportedVersions'][0], $discover['resultType'], isset($discover['ttlMs'])], ['2026-07-28', 'complete', true]);
check('modern tools', [$modern('tools/list')['body']['result']['resultType'], $modern('tools/list')['body']['result']['cacheScope']], ['complete', 'private']);
$future = $modern('tools/list', [], ['MCP-Protocol-Version' => '2099-01-01']);
check('unsupported version', [$future['status'], $future['body']['error']['code']], [400, -32022]);
$mismatch = $modern('tools/list', [], ['Mcp-Method' => 'tools/call']);
check('header mismatch', [$mismatch['status'], $mismatch['body']['error']['code']], [400, -32020]);
check('unknown method', [$modern('nope')['status'], $rpc('nope')['body']['error']['code']], [404, -32601]);
$call = fn (string $name, array $arguments = [], ?array $as = null) => $rpc('tools/call', ['name' => $name, 'arguments' => $arguments ?: new stdClass()], [], $as)['body']['result'];
$added = $modern('tools/call', ['name' => 'add_todo', 'arguments' => ['title' => 'Book dentist', 'when' => 'tomorrow', 'notes' => null, 'area' => 'Home']])['body']['result'];
check('agent adds', [$added['isError'], $added['structuredContent']['added']['added_by'], $added['structuredContent']['added']['when']], [false, 'Claude <b>', Recurrence::addDays($today, 1)]);
check('agent reads', in_array('Book dentist', array_column($call('list_todos', ['list' => 'upcoming'])['structuredContent']['items'], 'title'), true));
check('overview', $call('get_overview')['structuredContent']['areas'][0]['title'], 'Home');
check('agent told what went wrong', [$call('add_todo', ['title' => 'x', 'when' => 'whenever'])['isError'], $call('add_todo', ['title' => 'x', 'when' => 'whenever'])['structuredContent']['error']], [true, 'invalid_when']);
$id = $added['structuredContent']['added']['id'];
check('agent cannot edit without permission', $call('update_item', ['id' => $id, 'status' => 'completed'])['structuredContent']['error'], 'forbidden');
check('fixed token works for mcp', $call('update_item', ['id' => $id, 'status' => 'completed'], $editor)['structuredContent']['updated']['status'], 'completed');
check('long list says so', $call('list_todos', ['list' => 'logbook', 'limit' => 5])['structuredContent']['truncated']);
check('device token is not for mcp', $rpc('ping', [], [], $phone)['status'], 401);
check('agent items reach the apps', in_array('Book dentist', array_map(fn ($i) => $i['fields']['title'] ?? '', $sync($phone, 500)['body']['items']), true));
check('replayed code', form('/oauth/token', $exchange)['body']['error'], 'invalid_grant');
check('and it ends the connection', $rpc('ping')['status'], 401);

// Backup and restore
$copy = ($external ? '/tmp/whatnext-test-' . getmypid() : $temp) . '/backup.sqlite';
@mkdir(dirname($copy), 0777) && chmod(dirname($copy), 0777);
check('backup', str_starts_with(cli("backup $copy"), 'Saved'));
$epoch = $sync($phone, 0)['body']['epoch'];
http('POST', '/api/v1/todos', ['title' => 'After the backup'], $tool);
check('restore', str_starts_with(cli("restore $copy"), 'Restored'));
check('devices told to start over', $sync($phone, 0, [], $epoch)['status'], 409);
check('restored content', array_column(http('GET', '/api/v1/search?q=after+backup', null, $tool)['body']['items'], 'title'), []);

// Rate limit last: it locks this address out
for ($i = 0; $i < 10; $i++) {
    http('POST', '/api/v1/login', ['password' => 'guess']);
}
check('guessing is limited', http('POST', '/api/v1/login', ['password' => $password])['status'], 429);

echo $failures ? "$failures of $checks checks failed\n" : "All $checks checks passed\n";
exit($failures ? 1 : 0);
