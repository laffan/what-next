<?php
declare(strict_types=1);

/**
 * Items and the change feed.
 *
 * Every field of every item carries the time it was last written. Merging keeps the newest write per
 * field, so editing a title on the phone and a deadline on the Mac while both are offline keeps both.
 */
final class Store
{
    public const DEFAULTS = [
        'todo' => [
            'title' => '', 'notes' => '', 'status' => 'open', 'start' => 'inbox', 'startDate' => null, 'evening' => false,
            'deadline' => null, 'reminder' => null, 'tags' => [], 'area' => null, 'project' => null, 'heading' => null,
            'position' => 0, 'todayPosition' => 0, 'created' => 0, 'completed' => null, 'trashed' => false,
            'repeat' => null, 'source' => null, 'deleted' => false,
        ],
        'project' => [
            'title' => '', 'notes' => '', 'status' => 'open', 'start' => 'anytime', 'startDate' => null, 'evening' => false,
            'deadline' => null, 'reminder' => null, 'tags' => [], 'area' => null, 'position' => 0, 'todayPosition' => 0,
            'created' => 0, 'completed' => null, 'trashed' => false, 'source' => null, 'deleted' => false,
        ],
        'heading' => ['title' => '', 'project' => null, 'position' => 0, 'deleted' => false],
        'checklist' => ['title' => '', 'done' => false, 'todo' => null, 'position' => 0, 'deleted' => false],
        'area' => ['title' => '', 'tags' => [], 'position' => 0, 'deleted' => false],
        'tag' => ['title' => '', 'parent' => null, 'position' => 0, 'deleted' => false],
    ];

    /** How far ahead of the server a device clock may run before its timestamps are pulled back. */
    private const CLOCK_TOLERANCE_MS = 5000;

    public function __construct(public Db $db)
    {
    }

    public function get(string $id): ?array
    {
        $row = $this->db->row('SELECT * FROM items WHERE id = ? AND state < 2', [$id]);
        return $row ? self::hydrate($row) : null;
    }

    /** @return array<string, array> open, untrashed items plus areas, tags, headings and checklists, by id */
    public function live(): array
    {
        return $this->select('state = 0 AND open = 1');
    }

    /** @return array<string, array> */
    public function select(string $where, array $params = []): array
    {
        $items = [];
        foreach ($this->db->run("SELECT * FROM items WHERE $where", $params) as $row) {
            $items[$row['id']] = self::hydrate($row);
        }
        return $items;
    }

    /** Write fields as "now", creating the item if needed. Returns the item. */
    public function put(string $kind, string $id, array $fields): array
    {
        return $this->db->transaction(function () use ($kind, $id, $fields) {
            $row = $this->db->row('SELECT stamps FROM items WHERE id = ?', [$id]);
            $known = $row ? json_decode($row['stamps'], true) : [];
            $stamps = [];
            foreach ($fields as $name => $_) {
                $stamps[$name] = max(wn_now_ms(), ($known[$name] ?? 0) + 1);
            }
            $this->merge(['id' => $id, 'kind' => $kind, 'fields' => $fields, 'stamps' => $stamps], PHP_INT_MAX);
            return $this->get($id) ?? ['id' => $id, 'kind' => $kind, 'deleted' => true];
        });
    }

    /** One round of sync: apply the device's changes, then return what it has not seen. */
    public function sync(?string $epoch, int $cursor, array $changes, int $limit = 500): array
    {
        return $this->db->transaction(function () use ($epoch, $cursor, $changes, $limit) {
            $current = $this->db->meta('epoch');
            $head = (int) $this->db->meta('seq');
            if (($epoch !== null && $epoch !== $current) || $cursor > $head) {
                // The database was replaced or restored. The device has to offer everything it holds again.
                throw new HttpError(409, 'epoch_changed', 'This server has a different history. Send everything again from cursor 0.');
            }
            $rejected = [];
            foreach ($changes as $change) {
                try {
                    $this->merge(is_array($change) ? $change : [], wn_now_ms() + self::CLOCK_TOLERANCE_MS);
                } catch (InvalidArgumentException $e) {
                    $rejected[] = ['id' => $change['id'] ?? null, 'reason' => $e->getMessage()];
                }
            }
            $rows = $this->db->run('SELECT * FROM items WHERE seq > ? ORDER BY seq LIMIT ' . ($limit + 1), [$cursor])->fetchAll();
            $more = count($rows) > $limit;
            $rows = array_slice($rows, 0, $limit);
            return [
                'epoch' => $current,
                'cursor' => $rows ? (int) end($rows)['seq'] : $cursor,
                'more' => $more,
                'items' => array_map(fn ($row) => [
                    'id' => $row['id'],
                    'kind' => $row['kind'],
                    'fields' => (object) json_decode($row['data'], true),
                    'stamps' => (object) json_decode($row['stamps'], true),
                ], $rows),
                'rejected' => $rejected,
            ];
        });
    }

    private function merge(array $change, int $latest): void
    {
        ['id' => $id, 'kind' => $kind, 'fields' => $fields, 'stamps' => $incoming] = self::validate($change);
        $row = $this->db->row('SELECT kind, data, stamps FROM items WHERE id = ?', [$id]);
        if ($row && $row['kind'] !== $kind) {
            throw new InvalidArgumentException("This id already belongs to a {$row['kind']}.");
        }
        $data = $row ? json_decode($row['data'], true) : [];
        $stamps = $row ? json_decode($row['stamps'], true) : [];
        foreach ($fields as $name => $value) {
            $stamp = min($incoming[$name], $latest);
            if (!isset($stamps[$name]) || $stamp > $stamps[$name]) {
                $data[$name] = $value;
                $stamps[$name] = $stamp;
            }
        }
        $full = $data + self::DEFAULTS[$kind];
        if ($full['deleted']) {
            $data = ['deleted' => true]; // Keep only the tombstone.
        }
        // The feed position moves even when nothing won, so a device whose write lost gets the winner back.
        $seq = (int) $this->db->meta('seq') + 1;
        $this->db->setMeta('seq', (string) $seq);
        $this->db->run(
            'INSERT INTO items (id, kind, data, stamps, seq, open, state) VALUES (?, ?, ?, ?, ?, ?, ?)
             ON CONFLICT(id) DO UPDATE SET data = excluded.data, stamps = excluded.stamps, seq = excluded.seq,
                 open = excluded.open, state = excluded.state',
            [
                $id, $kind, self::encode($data), self::encode($stamps), $seq,
                ($full['status'] ?? 'open') === 'open' ? 1 : 0,
                $full['deleted'] ? 2 : (($full['trashed'] ?? false) ? 1 : 0),
            ]
        );
    }

    private static function validate(array $change): array
    {
        $id = $change['id'] ?? null;
        $kind = $change['kind'] ?? null;
        $fields = $change['fields'] ?? null;
        $stamps = $change['stamps'] ?? null;
        if (!is_string($id) || !preg_match('/^[A-Za-z0-9-]{8,64}$/', $id)) {
            throw new InvalidArgumentException('Invalid id.');
        }
        if (!is_string($kind) || !isset(self::DEFAULTS[$kind])) {
            throw new InvalidArgumentException('Unknown kind.');
        }
        if (!is_array($fields) || !is_array($stamps) || !$fields) {
            throw new InvalidArgumentException('Missing fields or stamps.');
        }
        foreach ($fields as $name => $value) {
            // Unknown fields pass through, so a newer app can sync through an older server.
            if (!is_string($name) || !preg_match('/^[a-z][A-Za-z0-9]{0,40}$/', $name)) {
                throw new InvalidArgumentException('Invalid field name.');
            }
            if (!is_int($stamps[$name] ?? null) || $stamps[$name] < 0) {
                throw new InvalidArgumentException("Missing timestamp for $name.");
            }
            if (array_key_exists($name, self::DEFAULTS[$kind]) && !self::isValid($name, $value)) {
                throw new InvalidArgumentException("Invalid value for $name.");
            }
        }
        return ['id' => $id, 'kind' => $kind, 'fields' => $fields, 'stamps' => $stamps];
    }

    private static function isValid(string $name, mixed $value): bool
    {
        $isId = fn ($v) => is_string($v) && preg_match('/^[A-Za-z0-9-]{8,64}$/', $v) === 1;
        return match ($name) {
            'title' => is_string($value) && strlen($value) <= 4000,
            'notes' => is_string($value) && strlen($value) <= 200000,
            'status' => in_array($value, ['open', 'completed', 'canceled'], true),
            'start' => in_array($value, ['inbox', 'anytime', 'someday'], true),
            'startDate', 'deadline' => $value === null || Recurrence::isDate($value),
            'reminder' => $value === null || (is_string($value) && preg_match('/^([01]\d|2[0-3]):[0-5]\d$/', $value) === 1),
            'evening', 'trashed', 'deleted', 'done' => is_bool($value),
            'tags' => is_array($value) && array_is_list($value) && array_filter($value, fn ($v) => !$isId($v)) === [],
            'area', 'project', 'heading', 'todo', 'parent' => $value === null || $isId($value),
            'position', 'todayPosition' => is_int($value) || is_float($value),
            'created' => is_int($value),
            'completed' => $value === null || is_int($value),
            'repeat' => $value === null || Recurrence::isRule($value),
            'source' => $value === null || (is_string($value) && strlen($value) <= 200),
            default => true,
        };
    }

    private static function hydrate(array $row): array
    {
        return ['id' => $row['id'], 'kind' => $row['kind']] + json_decode($row['data'], true) + self::DEFAULTS[$row['kind']];
    }

    private static function encode(array $value): string
    {
        return json_encode((object) $value, JSON_UNESCAPED_SLASHES | JSON_UNESCAPED_UNICODE | JSON_THROW_ON_ERROR);
    }

    public static function newId(): string
    {
        return self::uuid(random_bytes(16));
    }

    /** The same inputs give the same id everywhere, so two devices completing one repeating to-do create one successor. */
    public static function derivedId(string ...$parts): string
    {
        return self::uuid(hash('sha256', implode('|', $parts), true));
    }

    private static function uuid(string $bytes): string
    {
        return vsprintf('%s%s-%s-%s-%s-%s%s%s', str_split(bin2hex(substr($bytes, 0, 16)), 4));
    }
}
