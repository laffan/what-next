<?php
// Copy to config.php. deploy/install.sh does this for you.
return [
    // The public address, without a trailing slash. Agents sign in against exactly this address.
    'base_url' => 'https://todo.example.com',
    // Decides when "today" begins for agents and other tools. The apps use the device's own time zone.
    'timezone' => 'America/Los_Angeles',
    // Must be outside public/ and writable by the web server.
    'data_dir' => __DIR__ . '/data',
    // Browser-based MCP clients to allow, such as 'https://inspector.example.com'. Agents that connect from their servers need nothing here.
    'mcp_origins' => [],
];
