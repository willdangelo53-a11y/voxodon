<?php
// Can this web host run the Voxodon push relay? Upload this one file, open it once, read the result,
// then DELETE IT from the server.
//
//   https://your-site.example/check.php?key=<the key below>
//
// It sends nothing about you or your account. The only outside request is an empty, unauthenticated
// one to Apple's push server, which answers "MissingProviderToken" and proves the connection works.

$KEY = 'change-this-before-uploading';

if (!isset($_GET['key']) || !hash_equals($KEY, (string) $_GET['key'])) {
    http_response_code(404);
    exit;
}
header('Content-Type: text/plain; charset=utf-8');

$failures = 0;
function check(string $name, bool $ok, string $detail = ''): void {
    global $failures;
    if (!$ok) { $failures++; }
    echo str_pad($name, 36), $ok ? 'OK    ' : 'FAIL  ', $detail, "\n";
}

echo "Voxodon push relay: host check\n";
echo str_repeat('-', 70), "\n";

check('Served over HTTPS', !empty($_SERVER['HTTPS']) && $_SERVER['HTTPS'] !== 'off',
      'Mastodon only delivers push to https:// addresses');
check('PHP 8.0 or newer', version_compare(PHP_VERSION, '8.0.0', '>='), PHP_VERSION);
check('openssl extension', extension_loaded('openssl'));

// APNs requires HTTP/2, which needs a curl built with nghttp2.
$curl = function_exists('curl_version') ? curl_version() : [];
$http2 = defined('CURL_HTTP_VERSION_2_0') && !empty($curl['features']) && ($curl['features'] & CURL_VERSION_HTTP2);
check('curl with HTTP/2', $http2, 'curl ' . ($curl['version'] ?? 'missing'));

// Apple's push server wants a JWT signed with ES256 (P-256).
$signed = false;
if (extension_loaded('openssl')) {
    $key = @openssl_pkey_new(['curve_name' => 'prime256v1', 'private_key_type' => OPENSSL_KEYTYPE_EC]);
    $signed = $key && openssl_sign('test', $signature, $key, OPENSSL_ALGO_SHA256);
}
check('ES256 signing', (bool) $signed, 'needed to authenticate to Apple');

// The relay remembers which phone belongs to which Mastodon subscription.
$sqlite = extension_loaded('pdo_sqlite');
$mysql = extension_loaded('pdo_mysql');
check('Database (SQLite or MySQL)', $sqlite || $mysql,
      ($sqlite ? 'SQLite ' : '') . ($mysql ? 'MySQL' : ''));
check('Folder is writable', is_writable(__DIR__), 'a SQLite file would live outside the public folder');

// Can this host reach Apple over HTTP/2?
if ($http2) {
    $ch = curl_init('https://api.push.apple.com/3/device/00');
    curl_setopt_array($ch, [
        CURLOPT_HTTP_VERSION => CURL_HTTP_VERSION_2_0,
        CURLOPT_POST => true,
        CURLOPT_POSTFIELDS => '{}',
        CURLOPT_RETURNTRANSFER => true,
        CURLOPT_TIMEOUT => 10,
    ]);
    $body = curl_exec($ch);
    $code = curl_getinfo($ch, CURLINFO_RESPONSE_CODE);
    $version = curl_getinfo($ch, CURLINFO_HTTP_VERSION);
    $error = curl_error($ch);
    curl_close($ch);

    $reached = $code === 403 && is_string($body) && str_contains($body, 'MissingProviderToken');
    check('Reach Apple push over HTTP/2', $reached && $version === CURL_HTTP_VERSION_2_0,
          $reached ? 'Apple answered as expected' : "HTTP $code $error");
} else {
    check('Reach Apple push over HTTP/2', false, 'skipped: curl has no HTTP/2');
}

echo str_repeat('-', 70), "\n";
echo $failures === 0
    ? "All checks passed. This host can run the relay.\n"
    : "$failures check(s) failed. Copy this whole page back to me.\n";
echo "\nDelete this file from your server now.\n";
