<?php
declare(strict_types=1);

final class HttpError extends RuntimeException
{
    public function __construct(
        public int $status,
        public string $errorCode,
        string $message,
        public array $headers = [],
    ) {
        parent::__construct($message);
    }
}

final class Request
{
    private const MAX_BODY = 8 * 1024 * 1024;
    private ?string $body = null;

    public function __construct(public string $method, public string $path, public array $query)
    {
    }

    public static function current(): self
    {
        $path = parse_url($_SERVER['REQUEST_URI'] ?? '/', PHP_URL_PATH) ?: '/';
        return new self($_SERVER['REQUEST_METHOD'] ?? 'GET', rawurldecode($path), $_GET);
    }

    public function header(string $name): ?string
    {
        $key = strtoupper(str_replace('-', '_', $name));
        $value = $_SERVER["HTTP_$key"] ?? $_SERVER["REDIRECT_HTTP_$key"] ?? $_SERVER[$key] ?? null;
        return $value === null || $value === '' ? null : (string) $value;
    }

    public function contentType(): string
    {
        return strtolower(trim(explode(';', $this->header('Content-Type') ?? '')[0]));
    }

    public function body(): string
    {
        if ($this->body === null) {
            $this->body = (string) file_get_contents('php://input', false, null, 0, self::MAX_BODY + 1);
            if (strlen($this->body) > self::MAX_BODY) {
                throw new HttpError(413, 'too_large', 'Request body is too large.');
            }
        }
        return $this->body;
    }

    public function json(): array
    {
        $data = json_decode($this->body() === '' ? '{}' : $this->body(), true, 32);
        if (!is_array($data)) {
            throw new HttpError(400, 'invalid_json', 'The request body must be a JSON object.');
        }
        return $data;
    }

    public function bearer(): ?string
    {
        if (preg_match('/^Bearer\s+(\S+)$/i', $this->header('Authorization') ?? '', $m)) {
            return $m[1];
        }
        return $this->header('X-Api-Key');
    }

    public function ip(): string
    {
        return $_SERVER['REMOTE_ADDR'] ?? 'unknown';
    }
}

final class Response
{
    public static function json(mixed $data, int $status = 200, array $headers = []): void
    {
        self::send(
            json_encode($data, JSON_UNESCAPED_SLASHES | JSON_UNESCAPED_UNICODE | JSON_INVALID_UTF8_SUBSTITUTE | JSON_THROW_ON_ERROR),
            $status,
            ['Content-Type' => 'application/json; charset=utf-8'] + $headers
        );
    }

    public static function text(string $text, int $status = 200): void
    {
        self::send($text, $status, ['Content-Type' => 'text/plain; charset=utf-8']);
    }

    public static function send(string $body, int $status, array $headers): void
    {
        http_response_code($status);
        foreach ($headers + ['Cache-Control' => 'no-store', 'X-Content-Type-Options' => 'nosniff'] as $name => $value) {
            header("$name: $value");
        }
        if ($status !== 204 && $status !== 202) {
            echo $body;
        }
    }
}
