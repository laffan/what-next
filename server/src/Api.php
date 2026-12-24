<?php
declare(strict_types=1);

/** The REST API used by the apps (sync) and by other tools. Documented in docs/api.md. */
final class Api
{
    private const PLURALS = ['todos' => 'todo', 'projects' => 'project', 'areas' => 'area', 'headings' => 'heading', 'tags' => 'tag'];

    public function __construct(private Db $db, private Store $store, private Auth $auth)
    {
    }

    public function handle(Request $request, string $path): void
    {
        $parts = $path === '' ? [] : explode('/', $path);
        $method = $request->method;
        if ($parts === [] && $method === 'GET') {
            Response::json(['name' => 'What Next', 'version' => WN_VERSION, 'api' => 1]);
            return;
        }
        if ($parts === ['login'] && $method === 'POST') {
            $this->login($request);
            return;
        }
        $token = $this->auth->find($request->bearer(), ['device', 'personal']);
        if (!$token) {
            throw new HttpError(401, 'unauthorized', 'Send a valid token as "Authorization: Bearer …".', ['WWW-Authenticate' => 'Bearer']);
        }
        $need = function (string $scope) use ($token) {
            if (!Auth::allows($token, $scope)) {
                throw new HttpError(403, 'forbidden', "This token does not have the $scope permission.");
            }
        };
        $tasks = new Tasks($this->store, $token['type'] === 'personal' ? $token['name'] : null);

        if ($parts === ['logout'] && $method === 'POST') {
            $this->auth->revoke((string) $request->bearer());
            Response::send('', 204, []);
            return;
        }
        if ($parts === ['sync'] && $method === 'POST') {
            $need('sync');
            $input = $request->json();
            if (!is_int($input['cursor'] ?? null) || !is_array($input['changes'] ?? null)) {
                throw new HttpError(400, 'invalid_sync', 'Send "cursor" and "changes".');
            }
            $epoch = $input['epoch'] ?? null;
            Response::json($this->store->sync(is_string($epoch) ? $epoch : null, $input['cursor'], $input['changes']));
            return;
        }

        $limit = max(1, min(1000, (int) ($request->query['limit'] ?? 200)));
        $list = fn (array $items) => ($request->query['format'] ?? '') === 'text'
            ? Response::text(Tasks::asText(array_map(fn ($i) => $tasks->present($i), $items)))
            : Response::json(['items' => array_map(fn ($i) => $tasks->present($i), $items)]);
        $one = fn (array $item, int $status = 200) => Response::json(
            $tasks->present($item, true) + ($tasks->warnings ? ['warnings' => $tasks->warnings] : []),
            $status
        );
        $kind = self::PLURALS[$parts[0] ?? ''] ?? null;

        if ($method === 'GET') {
            $need('tasks.read');
            match (true) {
                $parts === ['overview'] => Response::json($tasks->overview()),
                $parts === ['search'] => $list($tasks->search((string) ($request->query['q'] ?? ''), !empty($request->query['completed']), $limit)),
                count($parts) === 2 && $parts[0] === 'lists' => $list($tasks->find($this->filter($request) + ['list' => $parts[1]], $limit)),
                $parts === ['todos'] => $list($tasks->find($this->filter($request), $limit)),
                $parts === ['projects'], $parts === ['areas'], $parts === ['tags'] => Response::json(['items' => $tasks->overview()[$parts[0]]]),
                count($parts) === 2 && $parts[0] === 'items' => $one($tasks->require($parts[1])),
                count($parts) === 2 && $kind !== null => $one($tasks->require($parts[1], [$kind])),
                default => throw self::notFound(),
            };
            return;
        }
        if ($kind === null) {
            throw self::notFound();
        }
        if ($method === 'POST' && count($parts) === 1) {
            $need('tasks.add');
            [$item, $created] = $tasks->create($kind, $this->input($request, $kind));
            $one($item, $created ? 201 : 200);
            return;
        }
        $need('tasks.edit');
        if ($method === 'PATCH' && count($parts) === 2) {
            $one($tasks->update($parts[1], $request->json(), [$kind]));
            return;
        }
        if ($method === 'DELETE' && count($parts) === 2 && ($kind === 'todo' || $kind === 'project')) {
            $one($tasks->update($parts[1], ['trashed' => true], [$kind])); // Moves to the Trash. Only the app empties it.
            return;
        }
        $statuses = ['complete' => 'completed', 'cancel' => 'canceled', 'reopen' => 'open'];
        if ($method === 'POST' && count($parts) === 3 && isset($statuses[$parts[2]])) {
            $tasks->require($parts[1], [$kind]);
            $one($tasks->setStatus($parts[1], $statuses[$parts[2]]));
            return;
        }
        throw self::notFound();
    }

    private function login(Request $request): void
    {
        $input = $request->json();
        if (!is_string($input['password'] ?? null) || !$this->auth->checkPassword($input['password'], $request->ip())) {
            throw new HttpError(401, 'wrong_password', 'That password is not right.');
        }
        $device = is_string($input['device'] ?? null) && $input['device'] !== '' ? $input['device'] : 'Device';
        Response::json(['token' => $this->auth->issue('device', $device, ['sync']), 'epoch' => $this->db->meta('epoch')]);
    }

    private function input(Request $request, string $kind): array
    {
        if ($request->contentType() !== 'text/plain') {
            return $request->json();
        }
        // The simplest thing that works from a shell or a form: first line is the title, the rest are notes.
        [$title, $notes] = explode("\n", trim($request->body()), 2) + [1 => ''];
        return ['title' => $title] + ($kind === 'todo' || $kind === 'project' ? ['notes' => trim($notes)] : []);
    }

    private function filter(Request $request): array
    {
        return array_filter(array_intersect_key($request->query, ['project' => 1, 'area' => 1, 'tag' => 1]), fn ($v) => is_string($v) && $v !== '');
    }

    private static function notFound(): HttpError
    {
        return new HttpError(404, 'not_found', 'There is no such endpoint. See docs/api.md.');
    }
}
