<?php
declare(strict_types=1);

const WN_VERSION = '0.1.0';

foreach (['Http', 'Db', 'Recurrence', 'Store', 'Tasks', 'Auth', 'OAuth', 'Api', 'Mcp'] as $file) {
    require_once __DIR__ . "/$file.php";
}

/** Settings from config.php (or the file named by WHATNEXT_CONFIG, which the tests use). */
function wn_config(): array
{
    static $config = null;
    if ($config === null) {
        $path = getenv('WHATNEXT_CONFIG') ?: dirname(__DIR__) . '/config.php';
        if (!is_file($path)) {
            throw new RuntimeException('Missing config.php. Copy config.sample.php or run deploy/install.sh.');
        }
        $config = (require $path) + ['timezone' => 'UTC', 'data_dir' => dirname(__DIR__) . '/data', 'mcp_origins' => []];
        $config['base_url'] = rtrim($config['base_url'], '/');
        date_default_timezone_set($config['timezone']);
    }
    return $config;
}

function wn_now_ms(): int
{
    return (int) floor(microtime(true) * 1000);
}
