<?php
declare(strict_types=1);

/**
 * What the lists mean, and the operations agents and other tools perform on them.
 * List membership is mirrored by Lists.swift; both are checked against shared/fixtures/lists.json.
 */
final class Tasks
{
    public const LISTS = ['inbox', 'today', 'upcoming', 'anytime', 'someday', 'logbook', 'trash'];

    /** @var array<string, array>|null */
    private ?array $live = null;
    /** @var string[] things the caller should know about but that did not stop the request */
    public array $warnings = [];

    public function __construct(public Store $store, private ?string $source = null, private ?string $today = null)
    {
        $this->today ??= date('Y-m-d');
    }

    // MARK: Reading

    private function live(): array
    {
        return $this->live ??= $this->store->live();
    }

    /** @return array[] */
    private function kind(string $kind): array
    {
        $items = array_values(array_filter($this->live(), fn ($i) => $i['kind'] === $kind));
        usort($items, fn ($a, $b) => [$a['position'], $a['id']] <=> [$b['position'], $b['id']]);
        return $items;
    }

    /** Raw items in a list, in display order. */
    public function items(string $list, int $limit = 1000): array
    {
        $byPosition = fn ($a, $b) => [$a['position'], $a['id']] <=> [$b['position'], $b['id']];
        if ($list === 'logbook' || $list === 'trash') {
            $where = $list === 'logbook' ? 'state = 0 AND open = 0' : 'state = 1';
            $items = array_values($this->store->select("$where AND kind IN ('todo', 'project') ORDER BY json_extract(data, '$.completed') DESC, seq DESC LIMIT $limit"));
            return $items;
        }
        $items = array_values(array_filter($this->live(), fn ($i) => match ($list) {
            'inbox' => $this->isInbox($i),
            'today' => $this->isToday($i),
            'upcoming' => $this->upcomingDate($i) !== null,
            'anytime' => $this->isAnytime($i),
            'someday' => $this->isSomeday($i),
            default => throw new HttpError(404, 'unknown_list', "Unknown list \"$list\". Use one of: " . implode(', ', self::LISTS) . '.'),
        }));
        usort($items, match ($list) {
            'today' => fn ($a, $b) => [$this->isEvening($a), $a['todayPosition'], $a['position'], $a['id']]
                <=> [$this->isEvening($b), $b['todayPosition'], $b['position'], $b['id']],
            'upcoming' => fn ($a, $b) => [$this->upcomingDate($a), $a['position'], $a['id']]
                <=> [$this->upcomingDate($b), $b['position'], $b['id']],
            default => $byPosition,
        });
        return array_slice($items, 0, $limit);
    }

    private function isTask(array $i): bool
    {
        return $i['kind'] === 'todo' || $i['kind'] === 'project';
    }

    /** A to-do is held back while its project is gone, in Someday, or scheduled for later. */
    private function isHeld(array $i): bool
    {
        if (empty($i['project'])) {
            return false;
        }
        $project = $this->live()[$i['project']] ?? null;
        return $project === null || $project['start'] === 'someday' || ($project['startDate'] ?? '') > $this->today;
    }

    private function isOrphan(array $i): bool
    {
        return !empty($i['project']) && !isset($this->live()[$i['project']]);
    }

    private function isInbox(array $i): bool
    {
        return $i['kind'] === 'todo' && $i['start'] === 'inbox' && !$i['project'] && !$i['area'];
    }

    private function isToday(array $i): bool
    {
        return $this->isTask($i) && !$this->isHeld($i)
            && (($i['startDate'] !== null && $i['startDate'] <= $this->today)
                || ($i['deadline'] !== null && $i['deadline'] <= $this->today));
    }

    private function isEvening(array $i): bool
    {
        return $i['evening'] && $i['startDate'] === $this->today;
    }

    private function upcomingDate(array $i): ?string
    {
        if (!$this->isTask($i) || $this->isOrphan($i) || $this->isToday($i)) {
            return null;
        }
        if ($i['startDate'] !== null && $i['startDate'] > $this->today) {
            return $i['startDate'];
        }
        return $i['deadline'] !== null && $i['deadline'] > $this->today ? $i['deadline'] : null;
    }

    private function isAnytime(array $i): bool
    {
        return $this->isTask($i) && $i['start'] === 'anytime' && !$this->isHeld($i)
            && ($i['startDate'] === null || $i['startDate'] <= $this->today);
    }

    private function isSomeday(array $i): bool
    {
        return $this->isTask($i) && $i['start'] === 'someday' && !$this->isHeld($i);
    }

    /** To-dos by container and tag. Tags match through projects, areas and parent tags, as in the app. */
    public function find(array $filter, int $limit = 200): array
    {
        $project = isset($filter['project']) ? $this->resolve('project', $filter['project'])['id'] : null;
        $area = isset($filter['area']) ? $this->resolve('area', $filter['area'])['id'] : null;
        $tag = isset($filter['tag']) ? $this->resolve('tag', $filter['tag'])['id'] : null;
        $items = isset($filter['list'])
            ? $this->items($filter['list'], $tag || $project || $area ? 5000 : $limit)
            : array_values(array_filter($this->live(), fn ($i) => $i['kind'] === 'todo' && !$this->isOrphan($i)));
        if (!isset($filter['list'])) {
            usort($items, fn ($a, $b) => [$a['position'], $a['id']] <=> [$b['position'], $b['id']]);
        }
        $items = array_filter($items, fn ($i) => ($project === null || ($i['project'] ?? null) === $project)
            && ($area === null || $this->areaOf($i) === $area)
            && ($tag === null || in_array($tag, $this->effectiveTags($i), true)));
        return array_slice(array_values($items), 0, $limit);
    }

    private function areaOf(array $i): ?string
    {
        return $i['area'] ?? (isset($i['project']) ? ($this->live()[$i['project']]['area'] ?? null) : null);
    }

    private function effectiveTags(array $i): array
    {
        $project = isset($i['project']) ? ($this->live()[$i['project']] ?? null) : null;
        $area = $this->live()[$this->areaOf($i) ?? ''] ?? null;
        $queue = [...$i['tags'], ...($project['tags'] ?? []), ...($area['tags'] ?? [])];
        $all = [];
        while ($queue) {
            $id = array_pop($queue);
            if (!isset($all[$id])) {
                $all[$id] = true;
                if ($parent = $this->live()[$id]['parent'] ?? null) {
                    $queue[] = $parent;
                }
            }
        }
        return array_map('strval', array_keys($all));
    }

    public function search(string $query, bool $includeCompleted = false, int $limit = 50): array
    {
        $words = preg_split('/\s+/u', mb_strtolower(trim($query)), -1, PREG_SPLIT_NO_EMPTY);
        if (!$words) {
            throw new HttpError(400, 'missing_query', 'Give at least one word to search for.');
        }
        $found = [];
        $pool = $this->live();
        if ($includeCompleted) {
            $pool += $this->store->select("state = 0 AND open = 0 ORDER BY seq DESC");
        }
        foreach ($pool as $item) {
            if (!$this->isTask($item)) {
                continue;
            }
            $title = mb_strtolower($item['title']);
            $text = $title . "\n" . mb_strtolower($item['notes']);
            foreach ($words as $word) {
                if (!str_contains($text, $word)) {
                    continue 2;
                }
            }
            $found[] = [str_contains($title, $words[0]) ? 0 : 1, $item['status'] === 'open' ? 0 : 1, $item];
        }
        usort($found, fn ($a, $b) => [$a[0], $a[1]] <=> [$b[0], $b[1]]);
        return array_slice(array_column($found, 2), 0, $limit);
    }

    public function overview(): array
    {
        $counts = [];
        foreach (['inbox', 'today', 'upcoming', 'anytime', 'someday'] as $list) {
            $counts[$list] = count($this->items($list));
        }
        $openTodos = array_count_values(array_filter(array_map(fn ($i) => $i['project'] ?? null, $this->kind('todo'))));
        return [
            'today' => $this->today,
            'timezone' => date_default_timezone_get(),
            'counts' => $counts,
            'areas' => array_map(fn ($a) => ['id' => $a['id'], 'title' => $a['title'], 'tags' => $this->tagTitles($a)], $this->kind('area')),
            'projects' => array_map(fn ($p) => [
                'id' => $p['id'],
                'title' => $p['title'],
                'area' => $this->live()[$p['area'] ?? '']['title'] ?? null,
                'when' => $this->when($p),
                'deadline' => $p['deadline'],
                'open_todos' => $openTodos[$p['id']] ?? 0,
                'headings' => array_values(array_map(
                    fn ($h) => $h['title'],
                    array_filter($this->kind('heading'), fn ($h) => $h['project'] === $p['id'])
                )),
            ], $this->kind('project')),
            'tags' => array_map(fn ($t) => ['id' => $t['id'], 'title' => $t['title'], 'parent' => $this->live()[$t['parent'] ?? '']['title'] ?? null], $this->kind('tag')),
        ];
    }

    // MARK: Presentation

    public function present(array $i, bool $detail = false): array
    {
        $ref = function (?string $id) {
            $target = $id === null ? null : ($this->live()[$id] ?? $this->store->get($id));
            return $target ? ['id' => $id, 'title' => $target['title']] : null;
        };
        if (!$this->isTask($i)) {
            $out = ['id' => $i['id'], 'type' => $i['kind'], 'title' => $i['title']];
            return match ($i['kind']) {
                'area' => $out + ['tags' => $this->tagTitles($i)],
                'heading' => $out + ['project' => $ref($i['project'])],
                'tag' => $out + ['parent' => $ref($i['parent'])],
                'checklist' => $out + ['done' => $i['done']],
            };
        }
        $out = [
            'id' => $i['id'],
            'type' => $i['kind'],
            'title' => $i['title'],
            'notes' => $i['notes'],
            'status' => $i['status'],
            'when' => $this->when($i),
            'reminder' => $i['reminder'],
            'deadline' => $i['deadline'],
            'tags' => $this->tagTitles($i),
            'area' => $ref($i['area']),
        ];
        if ($i['kind'] === 'todo') {
            $out['project'] = $ref($i['project']);
            $out['heading'] = $ref($i['heading']);
            $out['repeat'] = $i['repeat'];
            $out['checklist'] = array_map(
                fn ($c) => ['id' => $c['id'], 'title' => $c['title'], 'done' => $c['done']],
                $this->checklist($i['id'])
            );
        }
        $out['trashed'] = $i['trashed'];
        $out['created_at'] = self::iso($i['created']);
        $out['completed_at'] = self::iso($i['completed']);
        $out['added_by'] = $i['source'];
        if ($detail && $i['kind'] === 'project') {
            $out['headings'] = array_values(array_map(
                fn ($h) => ['id' => $h['id'], 'title' => $h['title']],
                array_filter($this->kind('heading'), fn ($h) => $h['project'] === $i['id'])
            ));
            $out['todos'] = array_values(array_map(
                fn ($t) => $this->present($t),
                array_filter($this->kind('todo'), fn ($t) => $t['project'] === $i['id'])
            ));
        }
        return $out;
    }

    private function checklist(string $todo): array
    {
        return array_values(array_filter($this->kind('checklist'), fn ($c) => $c['todo'] === $todo));
    }

    private function when(array $i): string
    {
        return match (true) {
            $i['start'] === 'inbox' => 'inbox',
            $i['start'] === 'someday' => 'someday',
            $i['startDate'] === null => 'anytime',
            $this->isEvening($i) => 'evening',
            $i['startDate'] <= $this->today => 'today',
            default => $i['startDate'],
        };
    }

    private function tagTitles(array $i): array
    {
        return array_values(array_filter(array_map(fn ($id) => $this->live()[$id]['title'] ?? null, $i['tags'])));
    }

    private static function iso(?int $ms): ?string
    {
        return $ms ? date('c', intdiv($ms, 1000)) : null;
    }

    public static function asText(array $presented): string
    {
        $lines = [];
        foreach ($presented as $i) {
            $box = match ($i['status'] ?? 'open') {
                'completed' => '[x]', 'canceled' => '[-]', default => '[ ]'
            };
            $extra = array_filter([
                $i['project']['title'] ?? $i['area']['title'] ?? null,
                $i['deadline'] ?? null ? "due {$i['deadline']}" : null,
                $i['tags'] ?? [] ? '#' . implode(' #', $i['tags']) : null,
            ]);
            $lines[] = "$box {$i['title']}" . ($extra ? ' (' . implode(', ', $extra) . ')' : '');
        }
        return implode("\n", $lines) . ($lines ? "\n" : '');
    }

    // MARK: Writing

    /** Find an area, project, tag or heading by id, or by title ignoring case. */
    public function resolve(string $kind, mixed $reference, ?string $project = null): array
    {
        if (is_array($reference)) {
            $reference = $reference['id'] ?? $reference['title'] ?? '';
        }
        if (!is_string($reference) || trim($reference) === '') {
            throw new HttpError(400, 'invalid_reference', "Give the $kind as an id or a title.");
        }
        $candidates = array_filter($this->kind($kind), fn ($i) => $kind !== 'heading' || $project === null || $i['project'] === $project);
        foreach ($candidates as $item) {
            if ($item['id'] === $reference) {
                return $item;
            }
        }
        $wanted = mb_strtolower(trim($reference));
        $matches = array_values(array_filter($candidates, fn ($i) => mb_strtolower(trim($i['title'])) === $wanted));
        if (count($matches) === 1) {
            return $matches[0];
        }
        if ($matches) {
            throw new HttpError(409, 'ambiguous', "Several {$kind}s are called \"$reference\". Use one of these ids: " . implode(', ', array_column($matches, 'id')) . '.');
        }
        $titles = array_slice(array_column($candidates, 'title'), 0, 40);
        throw new HttpError(404, "{$kind}_not_found", "No $kind called \"$reference\"." . ($titles ? ' Existing: ' . implode(', ', $titles) . '.' : ''));
    }

    public function require(string $id, ?array $kinds = null): array
    {
        $item = $this->store->get($id);
        if (!$item || ($kinds && !in_array($item['kind'], $kinds, true))) {
            throw new HttpError(404, 'not_found', "Nothing here has the id \"$id\".");
        }
        return $item;
    }

    /** Returns [item, created]. Passing an id makes a retry safe: the second call returns the first item. */
    public function create(string $kind, array $input): array
    {
        return $this->store->db->transaction(function () use ($kind, $input) {
            $id = Store::newId();
            if (isset($input['id'])) {
                if (!is_string($input['id']) || !preg_match('/^[A-Za-z0-9-]{8,64}$/', $input['id'])) {
                    throw new HttpError(400, 'invalid_id', 'An id is 8 to 64 letters, digits or hyphens. A UUID works.');
                }
                $id = strtolower($input['id']);
                $row = $this->store->db->row('SELECT kind, state FROM items WHERE id = ?', [$id]);
                if ($row && ($row['kind'] !== $kind || (int) $row['state'] === 2)) {
                    throw new HttpError(409, 'id_taken', 'That id is already used.');
                }
                if ($row) {
                    return [$this->require($id), false];
                }
            }
            if (!is_string($input['title'] ?? null) || trim($input['title']) === '') {
                throw new HttpError(400, 'missing_title', 'A title is required.');
            }
            $fields = $this->fields($kind, $input, null);
            // New to-dos come first, as in the app. Only in a project do they keep the order in which they were added.
            $fields['position'] ??= $kind === 'todo' && empty($fields['project']) ? $this->top('position') : $this->end($kind, 'position');
            if ($kind === 'todo' || $kind === 'project') {
                $fields += [
                    'start' => $kind === 'todo' && empty($fields['project']) && empty($fields['area']) ? 'inbox' : 'anytime',
                    'todayPosition' => $kind === 'todo' ? $this->top('todayPosition') : $this->end($kind, 'todayPosition'),
                    'created' => wn_now_ms(),
                    'source' => $this->source,
                ];
            }
            $this->store->put($kind, $id, $fields + Store::DEFAULTS[$kind]);
            $this->live = null;
            if ($kind === 'todo' && isset($input['checklist'])) {
                $this->setChecklist($id, $input['checklist']);
            }
            if ($kind === 'project') {
                foreach ($this->listOf($input, 'headings') as $title) {
                    $this->create('heading', ['title' => $title, 'project' => $id]);
                }
                foreach ($this->listOf($input, 'todos') as $todo) {
                    $this->create('todo', ['project' => $id] + (is_string($todo) ? ['title' => $todo] : (array) $todo));
                }
            }
            return [$this->require($id), true];
        });
    }

    public function update(string $id, array $input, ?array $kinds = null): array
    {
        return $this->store->db->transaction(function () use ($id, $input, $kinds) {
            $item = $this->require($id, $kinds);
            $fields = $this->fields($item['kind'], $input, $item);
            // Only what changed gets a new timestamp, so an edit made offline elsewhere is not overwritten for nothing.
            $fields = array_filter($fields, fn ($value, $name) => $value !== $item[$name], ARRAY_FILTER_USE_BOTH);
            if ($fields) {
                $this->store->put($item['kind'], $id, $fields);
                $this->live = null;
            }
            if ($item['kind'] === 'todo' && isset($input['checklist'])) {
                $this->setChecklist($id, $input['checklist']);
            }
            if (isset($input['status'])) {
                $this->setStatus($id, (string) $input['status']);
            }
            return $this->require($id);
        });
    }

    public function setStatus(string $id, string $status): array
    {
        if (!in_array($status, ['open', 'completed', 'canceled'], true)) {
            throw new HttpError(400, 'invalid_status', 'Status is open, completed or canceled.');
        }
        return $this->store->db->transaction(function () use ($id, $status) {
            $item = $this->require($id, ['todo', 'project']);
            if ($item['status'] === $status) {
                return $item;
            }
            $this->store->put($item['kind'], $id, ['status' => $status, 'completed' => $status === 'open' ? null : wn_now_ms()]);
            if ($item['kind'] === 'project' && $status !== 'open') {
                foreach ($this->kind('todo') as $todo) {
                    if ($todo['project'] === $id) {
                        // The project is over, so its repeating to-dos stop too.
                        $this->store->put('todo', $todo['id'], ['status' => $status, 'completed' => wn_now_ms(), 'repeat' => null]);
                    }
                }
            }
            if ($item['kind'] === 'todo' && $item['repeat'] !== null) {
                $status === 'open' ? $this->removeSuccessor($item) : ($item['status'] === 'open' && $this->createSuccessor($item));
            }
            $this->live = null;
            return $this->require($id);
        });
    }

    /** Completing a repeating to-do creates the next one. Its id is derived, so doing this twice is harmless. */
    private function createSuccessor(array $item): void
    {
        $anchor = $item['startDate'] ?? $item['deadline'] ?? $this->today;
        $next = Recurrence::next($item['repeat'], $anchor, $this->today);
        $id = Store::derivedId($item['id'], 'next');
        $deadline = null;
        if ($item['deadline'] !== null) {
            $deadline = $item['startDate'] === null ? $next : Recurrence::addDays($next, Recurrence::days($item['startDate'], $item['deadline']));
        }
        $fields = array_diff_key($item, ['id' => 1, 'kind' => 1]);
        $this->store->put('todo', $id, [
            'status' => 'open', 'completed' => null, 'trashed' => false, 'deleted' => false, 'created' => wn_now_ms(),
            'start' => 'anytime', 'deadline' => $deadline,
            'startDate' => $item['startDate'] === null && $item['deadline'] !== null ? null : $next,
        ] + $fields);
        foreach ($this->checklist($item['id']) as $line) {
            $this->store->put('checklist', Store::derivedId($id, $line['id']), [
                'title' => $line['title'], 'done' => false, 'todo' => $id, 'position' => $line['position'], 'deleted' => false,
            ]);
        }
    }

    private function removeSuccessor(array $item): void
    {
        $next = $this->store->get(Store::derivedId($item['id'], 'next'));
        if ($next && $next['status'] === 'open') {
            $this->store->put('todo', $next['id'], ['deleted' => true]);
        }
    }

    private function setChecklist(string $todo, mixed $lines): void
    {
        if (!is_array($lines) || !array_is_list($lines) || count($lines) > 200) {
            throw new HttpError(400, 'invalid_checklist', 'The checklist is a list of titles, or of {"title", "done"} objects.');
        }
        $existing = $this->checklist($todo);
        foreach ($lines as $n => $line) {
            $title = is_string($line) ? $line : ($line['title'] ?? null);
            if (!is_string($title)) {
                throw new HttpError(400, 'invalid_checklist', 'Every checklist line needs a title.');
            }
            $match = null;
            foreach ($existing as $key => $old) {
                if ((is_array($line) && ($line['id'] ?? null) === $old['id']) || $old['title'] === $title) {
                    $match = $old;
                    unset($existing[$key]);
                    break;
                }
            }
            $done = is_array($line) && isset($line['done']) ? (bool) $line['done'] : ($match['done'] ?? false);
            $this->store->put('checklist', $match['id'] ?? Store::newId(), ['title' => $title, 'done' => $done, 'todo' => $todo, 'position' => ($n + 1) * 1024, 'deleted' => false]);
        }
        foreach ($existing as $old) {
            $this->store->put('checklist', $old['id'], ['deleted' => true]);
        }
        $this->live = null;
    }

    /** Translate request input into stored fields. Only keys present in the input are touched. */
    private function fields(string $kind, array $input, ?array $current): array
    {
        $fields = [];
        $task = $kind === 'todo' || $kind === 'project';
        foreach (['title' => 4000, 'notes' => 200000] as $name => $max) {
            if (isset($input[$name]) && ($name === 'title' || $task)) {
                if (!is_string($input[$name]) || strlen($input[$name]) > $max) {
                    throw new HttpError(400, "invalid_$name", "The $name must be text of at most $max bytes.");
                }
                $fields[$name] = $name === 'title' ? trim(preg_replace('/\s*\R\s*/u', ' ', $input[$name]) ?? '') : $input[$name];
                if ($name === 'title' && $fields[$name] === '') {
                    throw new HttpError(400, 'missing_title', 'The title cannot be empty.');
                }
            }
        }
        if (isset($input['tags']) && ($task || $kind === 'area')) {
            $fields['tags'] = [];
            foreach ($this->listOf($input, 'tags') as $tag) {
                try {
                    $fields['tags'][] = $this->resolve('tag', $tag)['id'];
                } catch (HttpError) {
                    $this->warnings[] = 'Ignored unknown tag ' . json_encode($tag, JSON_UNESCAPED_UNICODE) . '. Create it first.';
                }
            }
            $fields['tags'] = array_values(array_unique($fields['tags']));
        }
        if ($kind === 'tag' && array_key_exists('parent', $input)) {
            $fields['parent'] = $input['parent'] === null ? null : $this->resolve('tag', $input['parent'])['id'];
        }
        if ($kind === 'heading' && ($current === null || isset($input['project']))) {
            $fields['project'] = $this->resolve('project', $input['project'] ?? null)['id'];
        }
        if (!$task) {
            return $fields;
        }
        if (array_key_exists('append_notes', $input) && is_string($input['append_notes'])) {
            $before = $fields['notes'] ?? $current['notes'] ?? '';
            $fields['notes'] = ltrim($before . "\n" . $input['append_notes'], "\n");
        }
        if (array_key_exists('area', $input)) {
            $fields['area'] = $input['area'] === null ? null : $this->resolve('area', $input['area'])['id'];
            if ($kind === 'todo' && $fields['area'] !== null) {
                $fields += ['project' => null, 'heading' => null];
            }
        }
        if ($kind === 'todo' && array_key_exists('project', $input)) {
            $fields['heading'] = null;
            $fields['project'] = null;
            if ($input['project'] !== null) {
                $fields['project'] = $this->resolve('project', $input['project'])['id'];
                $fields['area'] = null;
            }
        }
        if ($kind === 'todo' && isset($input['heading'])) {
            $heading = $this->resolve('heading', $input['heading'], $fields['project'] ?? $current['project'] ?? null);
            $fields = ['heading' => $heading['id'], 'project' => $heading['project'], 'area' => null] + $fields;
        }
        if (isset($input['when'])) {
            $fields = $this->parseWhen($kind, $input['when']) + $fields;
            if ($fields['start'] === 'inbox') {
                $fields = ['project' => null, 'area' => null, 'heading' => null] + $fields;
            }
        } elseif (($current['start'] ?? null) === 'inbox' && (!empty($fields['project']) || !empty($fields['area']))) {
            $fields['start'] = 'anytime';
        }
        if (array_key_exists('deadline', $input)) {
            $fields['deadline'] = $input['deadline'] === null ? null : $this->date($input['deadline'], 'deadline');
        }
        $startDate = array_key_exists('startDate', $fields) ? $fields['startDate'] : ($current['startDate'] ?? null);
        if (isset($input['reminder'])) {
            if (!is_string($input['reminder']) || !preg_match('/^([01]?\d|2[0-3]):([0-5]\d)$/', $input['reminder'], $m)) {
                throw new HttpError(400, 'invalid_reminder', 'A reminder is a 24-hour time such as "09:30".');
            }
            if ($startDate === null) {
                throw new HttpError(400, 'reminder_needs_date', 'A reminder needs "when" to be today, evening or a date.');
            }
            $fields['reminder'] = sprintf('%02d:%s', $m[1], $m[2]);
        } elseif (array_key_exists('reminder', $input) || (isset($input['when']) && $startDate === null)) {
            $fields['reminder'] = null;
        }
        if ($kind === 'todo' && array_key_exists('repeat', $input)) {
            if ($input['repeat'] !== null && !Recurrence::isRule($input['repeat'])) {
                throw new HttpError(400, 'invalid_repeat', 'Repeat looks like {"unit": "week", "every": 1, "weekdays": [1], "mode": "schedule"}.');
            }
            $fields['repeat'] = $input['repeat'];
        }
        if (isset($input['trashed'])) {
            $fields['trashed'] = (bool) $input['trashed'];
        }
        return $fields;
    }

    private function parseWhen(string $kind, mixed $when): array
    {
        $when = is_string($when) ? strtolower(trim($when)) : '';
        $on = fn (string $date, bool $evening = false) => ['start' => 'anytime', 'startDate' => $date, 'evening' => $evening];
        return match (true) {
            $when === 'today' => $on($this->today),
            $when === 'evening', $when === 'tonight', $when === 'this evening' => $on($this->today, true),
            $when === 'tomorrow' => $on(Recurrence::addDays($this->today, 1)),
            $when === 'anytime', $when === 'someday' => ['start' => $when, 'startDate' => null, 'evening' => false],
            $when === 'inbox' && $kind === 'todo' => ['start' => 'inbox', 'startDate' => null, 'evening' => false],
            default => $on($this->date($when, 'when')),
        };
    }

    private function date(mixed $value, string $name): string
    {
        if ($value === 'today' || $value === 'tomorrow') {
            return Recurrence::addDays($this->today, $value === 'today' ? 0 : 1);
        }
        if (!Recurrence::isDate($value)) {
            throw new HttpError(400, "invalid_$name", $name === 'when'
                ? 'When is today, evening, tomorrow, anytime, someday, inbox or a date like 2027-01-31.'
                : "The $name is a date like 2027-01-31.");
        }
        return $value;
    }

    private function listOf(array $input, string $name): array
    {
        $value = $input[$name] ?? [];
        if (is_string($value)) {
            return [$value];
        }
        if (!is_array($value) || !array_is_list($value) || count($value) > 500) {
            throw new HttpError(400, "invalid_$name", "\"$name\" must be a list.");
        }
        return $value;
    }

    /** Above every other to-do and project */
    private function top(string $field): float|int
    {
        $values = array_map(fn ($i) => $i[$field] ?? 0, array_filter($this->live(), $this->isTask(...)));
        return ($values ? min($values) : 2048) - 1024;
    }

    private function end(string $kind, string $field): float|int
    {
        $values = array_map(fn ($i) => $i[$field] ?? 0, array_filter($this->live(), fn ($i) => $kind === 'todo' || $kind === 'project' ? $this->isTask($i) : $i['kind'] === $kind));
        return ($values ? max($values) : 0) + 1024;
    }
}
