<?php
/**
 * Voxodon push relay.
 *
 * Mastodon sends each notification, encrypted for the phone, to /push/<id>. This script hands the
 * encrypted bytes to Apple's push service untouched; the app decrypts them on the phone. The relay
 * never sees what a notification says and never stores one.
 *
 *   POST   /register          app: store a device token, get a push address back
 *   PUT    /device/<id>       app: set the Mastodon server's VAPID key, or a new device token
 *   DELETE /device/<id>       app: remove the registration
 *   POST   /push/<id>         Mastodon: an encrypted notification to forward
 *   GET    /health
 *
 * Security notes are in SECURITY.md next to this folder.
 */
declare(strict_types=1);

// Nothing about this server (paths, versions, stack traces) may ever reach a visitor.
ini_set('display_errors', '0');
ini_set('log_errors', '1');
error_reporting(E_ALL);
umask(0077);                                   // every file this script creates is private to its owner
set_exception_handler(static function (Throwable $e): void {
    error_log('voxodon-relay: ' . get_class($e));  // the class only: messages can contain paths or tokens
    fail(500, 'internal error');
});

// ---------------------------------------------------------------------------------------------
// Responses

function fail(int $status, string $message): never {
    respond($status, ['error' => $message]);
}

function respond(int $status, array $body = []): never {
    header_remove('X-Powered-By');                // don't advertise the PHP version
    http_response_code($status);
    header('Content-Type: application/json');
    header('Cache-Control: no-store');
    header('X-Content-Type-Options: nosniff');
    header('Referrer-Policy: no-referrer');
    if (is_https()) {
        header('Strict-Transport-Security: max-age=31536000');
    }
    echo $body ? json_encode($body, JSON_UNESCAPED_SLASHES) : '';
    exit;
}

function is_https(): bool {
    return (!empty($_SERVER['HTTPS']) && $_SERVER['HTTPS'] !== 'off')
        || ($_SERVER['HTTP_X_FORWARDED_PROTO'] ?? '') === 'https';
}

// ---------------------------------------------------------------------------------------------
// Configuration, and refusing to run in an unsafe setup

$configPath = getenv('MONO_RELAY_CONFIG') ?: dirname(__DIR__, 2) . '/voxodon-relay/config.php';
if (!is_file($configPath)) {
    error_log('voxodon-relay: config file not found');
    fail(500, 'relay is not configured');
}
$config = require $configPath;

/** True if $path is inside the folder this script is served from, i.e. downloadable. */
function inside_web_root(string $path): bool {
    $root = realpath(__DIR__);
    $real = realpath($path) ?: realpath(dirname($path));
    return $root !== false && $real !== false && ($real === $root || str_starts_with($real . '/', $root . '/'));
}

// The signing key and the database must never be somewhere a browser could fetch them.
if (inside_web_root($config['key_file']) || inside_web_root($config['db_path'])) {
    error_log('voxodon-relay: key file or database is inside the public folder; refusing to run');
    fail(500, 'relay is misconfigured');
}
if (($config['require_https'] ?? true) && !is_https()) {
    fail(400, 'https is required');
}

// ---------------------------------------------------------------------------------------------
// Helpers

function b64url(string $raw): string {
    return rtrim(strtr(base64_encode($raw), '+/', '-_'), '=');
}

function b64url_decode(string $s): string|false {
    return base64_decode(strtr($s, '-_', '+/') . str_repeat('=', (4 - strlen($s) % 4) % 4), true);
}

function db(): PDO {
    global $config;
    static $pdo = null;
    if ($pdo) {
        return $pdo;
    }
    $isNew = !is_file($config['db_path']);
    $pdo = new PDO('sqlite:' . $config['db_path']);
    $pdo->setAttribute(PDO::ATTR_ERRMODE, PDO::ERRMODE_EXCEPTION);
    $pdo->exec('PRAGMA busy_timeout = 5000');
    $pdo->exec('CREATE TABLE IF NOT EXISTS devices (
        id TEXT PRIMARY KEY, device_token TEXT NOT NULL, env TEXT NOT NULL,
        manage_hash TEXT NOT NULL, vapid_key TEXT, created INTEGER NOT NULL)');
    $pdo->exec('CREATE TABLE IF NOT EXISTS limits (
        bucket TEXT NOT NULL, window INTEGER NOT NULL, hits INTEGER NOT NULL,
        PRIMARY KEY (bucket, window))');
    if ($isNew) {
        chmod($config['db_path'], 0600);
    }
    return $pdo;
}

/** Allows at most $max calls per $seconds for a bucket. Returns false once the limit is passed. */
function allow(string $bucket, int $max, int $seconds): bool {
    $window = intdiv(time(), $seconds);
    $pdo = db();
    $pdo->prepare('DELETE FROM limits WHERE window < ?')->execute([$window - 1]);
    $pdo->prepare('INSERT INTO limits (bucket, window, hits) VALUES (?, ?, 1)
                   ON CONFLICT(bucket, window) DO UPDATE SET hits = hits + 1')->execute([$bucket, $window]);
    $stmt = $pdo->prepare('SELECT hits FROM limits WHERE bucket = ? AND window = ?');
    $stmt->execute([$bucket, $window]);
    return (int) $stmt->fetchColumn() <= $max;
}

/** Reads a request body, never more than $limit bytes, whatever the sender claims. */
function read_body(int $limit): string|false {
    $stream = fopen('php://input', 'r');
    $data = stream_get_contents($stream, $limit + 1);
    fclose($stream);
    return ($data === false || strlen($data) > $limit) ? false : $data;
}

function json_body(): array {
    $raw = read_body(4096);
    $data = json_decode($raw === false ? '' : $raw, true);
    return is_array($data) ? $data : [];
}

function own_base_url(string $basePath): string {
    return (is_https() ? 'https' : 'http') . '://' . $_SERVER['HTTP_HOST'] . $basePath;
}

function valid_device_token(mixed $token): bool {
    return is_string($token) && preg_match('/^[0-9a-f]{64,200}$/', strtolower($token)) === 1;
}

/** An uncompressed P-256 public key (65 bytes, base64url) that is really a point on the curve. */
function valid_vapid_key(mixed $key): bool {
    if (!is_string($key) || !preg_match('/^[A-Za-z0-9_-]{87}$/', $key)) {
        return false;
    }
    $raw = b64url_decode($key);
    return $raw !== false && strlen($raw) === 65 && $raw[0] === "\x04" && openssl_pkey_get_public(ec_public_pem($raw)) !== false;
}

function ec_public_pem(string $point): string {
    $der = hex2bin('3059301306072a8648ce3d020106082a8648ce3d030107034200') . $point;
    return "-----BEGIN PUBLIC KEY-----\n" . chunk_split(base64_encode($der), 64, "\n") . "-----END PUBLIC KEY-----\n";
}

// ---------------------------------------------------------------------------------------------
// Checking that a push really comes from the Mastodon server (VAPID, RFC 8292)
//
// Every push carries a short-lived token signed by the Mastodon server's own key. The app tells
// the relay that server's public key when it subscribes. Without this check, anyone who learned a
// push address could send notifications to the phone.

function raw_to_der(string $raw): string {
    $int = static function (string $bytes): string {
        $bytes = ltrim($bytes, "\x00");
        if ($bytes === '' || ord($bytes[0]) & 0x80) {
            $bytes = "\x00" . $bytes;
        }
        return "\x02" . chr(strlen($bytes)) . $bytes;
    };
    $body = $int(substr($raw, 0, 32)) . $int(substr($raw, 32, 32));
    return "\x30" . chr(strlen($body)) . $body;
}

function vapid_ok(?string $storedKey): bool {
    if ($storedKey === null) {
        return false;                                       // not finished setting up yet
    }
    $header = $_SERVER['HTTP_AUTHORIZATION'] ?? $_SERVER['REDIRECT_HTTP_AUTHORIZATION'] ?? '';
    if (!preg_match('/^vapid\s+t=([A-Za-z0-9_\-]+\.[A-Za-z0-9_\-]+\.[A-Za-z0-9_\-]+),\s*k=([A-Za-z0-9_\-=]+)$/i', trim($header), $m)) {
        return false;
    }
    [$jwt, $k] = [$m[1], rtrim($m[2], '=')];
    if (!hash_equals($storedKey, $k)) {
        return false;                                       // signed by some other server's key
    }
    [$h, $c, $s] = explode('.', $jwt);
    $head = json_decode((string) b64url_decode($h), true);
    $claims = json_decode((string) b64url_decode($c), true);
    $sig = b64url_decode($s);
    if (!is_array($head) || !is_array($claims) || $sig === false || strlen($sig) !== 64 || ($head['alg'] ?? '') !== 'ES256') {
        return false;
    }
    $key = openssl_pkey_get_public(ec_public_pem((string) b64url_decode($storedKey)));
    if (!$key || openssl_verify("$h.$c", raw_to_der($sig), $key, OPENSSL_ALGO_SHA256) !== 1) {
        return false;
    }
    // Expires within a day (the standard's maximum), and was meant for this host and no other.
    $exp = $claims['exp'] ?? 0;
    $audHost = parse_url((string) ($claims['aud'] ?? ''), PHP_URL_HOST);
    $ownHost = parse_url('//' . $_SERVER['HTTP_HOST'], PHP_URL_HOST);
    return is_int($exp) && $exp > time() && $exp < time() + 86400 + 300 && $audHost !== null && $audHost === $ownHost;
}

// ---------------------------------------------------------------------------------------------
// Apple push authentication: a short-lived JWT signed with the .p8 key from the developer portal.

function der_to_raw(string $der, int $size = 32): string {
    // ECDSA signatures from OpenSSL are DER (two integers); Apple wants the two integers joined.
    $offset = 2 + ((ord($der[1]) & 0x80) ? (ord($der[1]) & 0x7f) : 0);
    $parts = [];
    for ($i = 0; $i < 2; $i++) {
        $length = ord($der[$offset + 1]);
        $int = substr($der, $offset + 2, $length);
        $parts[] = str_pad(ltrim($int, "\x00"), $size, "\x00", STR_PAD_LEFT);
        $offset += 2 + $length;
    }
    return $parts[0] . $parts[1];
}

function apns_token(bool $forceNew = false): string {
    global $config;
    // Apple wants the same token reused for 20 to 60 minutes, so it's cached beside the database.
    $cache = dirname($config['db_path']) . '/apns-token.json';
    if (!$forceNew && is_file($cache)) {
        $saved = json_decode((string) file_get_contents($cache), true);
        // Only reuse a token made with the key and team that are in the config right now, so
        // switching to a new key takes effect at once instead of after the old token expires.
        if (is_array($saved) && time() - (int) $saved['iat'] < 2400
            && ($saved['kid'] ?? null) === $config['key_id'] && ($saved['iss'] ?? null) === $config['team_id']) {
            return $saved['token'];
        }
    }
    $key = openssl_pkey_get_private('file://' . $config['key_file']);
    if (!$key) {
        throw new RuntimeException('cannot read the APNs key file');
    }
    $issued = time();
    $signing = b64url(json_encode(['alg' => 'ES256', 'kid' => $config['key_id']]))
        . '.' . b64url(json_encode(['iss' => $config['team_id'], 'iat' => $issued]));
    openssl_sign($signing, $der, $key, OPENSSL_ALGO_SHA256);
    $token = $signing . '.' . b64url(der_to_raw($der));

    $tmp = $cache . '.' . bin2hex(random_bytes(4));
    file_put_contents($tmp, json_encode(['token' => $token, 'iat' => $issued,
                                          'kid' => $config['key_id'], 'iss' => $config['team_id']]));
    chmod($tmp, 0600);
    rename($tmp, $cache);
    return $token;
}

/** @return array{0:int,1:string} Apple's HTTP status and its "reason" text. */
function send_to_apns(string $deviceToken, string $env, string $json, int $ttl, bool $retry = true): array {
    global $config;
    $bases = $config['apns_base'] ?? [
        'production' => 'https://api.push.apple.com',
        'sandbox' => 'https://api.sandbox.push.apple.com',
    ];
    $ch = curl_init($bases[$env] . '/3/device/' . $deviceToken);
    curl_setopt_array($ch, [
        CURLOPT_HTTP_VERSION => CURL_HTTP_VERSION_2TLS,   // Apple refuses HTTP/1.1
        CURLOPT_POST => true,
        CURLOPT_POSTFIELDS => $json,
        CURLOPT_RETURNTRANSFER => true,
        CURLOPT_TIMEOUT => 10,
        CURLOPT_FOLLOWLOCATION => false,                   // never let a redirect carry the token elsewhere
        CURLOPT_HTTPHEADER => [
            'authorization: bearer ' . apns_token(!$retry),
            'apns-topic: ' . $config['bundle_id'],
            'apns-push-type: alert',
            'apns-priority: 10',
            'apns-expiration: ' . (time() + $ttl),
            'content-type: application/json',
        ],
    ]);
    $body = curl_exec($ch);
    $status = (int) curl_getinfo($ch, CURLINFO_RESPONSE_CODE);
    $reason = is_string($body) ? ((json_decode($body, true)['reason'] ?? '')) : '';

    // An expired or rejected provider token is ours to fix: make a new one and try once more.
    if ($retry && $status === 403 && in_array($reason, ['ExpiredProviderToken', 'InvalidProviderToken'], true)) {
        return send_to_apns($deviceToken, $env, $json, $ttl, false);
    }
    return [$status, is_string($reason) ? $reason : ''];
}

// ---------------------------------------------------------------------------------------------
// Routing

$basePath = rtrim(str_replace('\\', '/', dirname($_SERVER['SCRIPT_NAME'])), '/');
$path = '/' . trim(substr((string) parse_url($_SERVER['REQUEST_URI'], PHP_URL_PATH), strlen($basePath)), '/');
$method = $_SERVER['REQUEST_METHOD'];
$ip = $_SERVER['REMOTE_ADDR'] ?? 'unknown';

if ($path === '/health' && $method === 'GET') {
    // Also says whether the Authorization header survives this host's web server, which the push
    // check depends on:  curl -H 'Authorization: vapid t=a.b.c,k=x' https://your-site/relay/health
    // The rewrite rule that passes the header through sets the variable even when the header is
    // absent, so an empty value doesn't count.
    $sawHeader = ($_SERVER['HTTP_AUTHORIZATION'] ?? $_SERVER['REDIRECT_HTTP_AUTHORIZATION'] ?? '') !== '';
    respond(200, ['ok' => true, 'authorization_header' => $sawHeader]);
}

if ($path === '/register' && $method === 'POST') {
    if (!allow("register:$ip", 30, 3600)) {
        fail(429, 'too many registrations, try again later');
    }
    $in = json_body();
    $env = $in['environment'] ?? 'production';
    if (!valid_device_token($in['device_token'] ?? null) || !in_array($env, ['production', 'sandbox'], true)) {
        fail(400, 'a hex device_token and an environment of production or sandbox are required');
    }
    // Registrations that never finished setting up (no Mastodon server key after an hour) are junk.
    db()->prepare('DELETE FROM devices WHERE vapid_key IS NULL AND created < ?')->execute([time() - 3600]);

    $id = bin2hex(random_bytes(16));
    $manage = bin2hex(random_bytes(16));
    db()->prepare('INSERT INTO devices (id, device_token, env, manage_hash, created) VALUES (?, ?, ?, ?, ?)')
        ->execute([$id, strtolower($in['device_token']), $env, hash('sha256', $manage), time()]);
    respond(201, ['id' => $id, 'push_url' => own_base_url($basePath) . '/push/' . $id, 'manage_token' => $manage]);
}

if (preg_match('#^/device/([0-9a-f]{32})$#', $path, $m) && in_array($method, ['PUT', 'DELETE'], true)) {
    $stmt = db()->prepare('SELECT manage_hash FROM devices WHERE id = ?');
    $stmt->execute([$m[1]]);
    $hash = $stmt->fetchColumn();
    $given = (string) ($_SERVER['HTTP_X_MANAGE_TOKEN'] ?? '');
    // Same answer for "no such device" and "wrong token", so ids can't be probed.
    if (!$hash || !hash_equals((string) $hash, hash('sha256', $given))) {
        fail(404, 'not found');
    }
    if ($method === 'DELETE') {
        db()->prepare('DELETE FROM devices WHERE id = ?')->execute([$m[1]]);
        respond(200, ['ok' => true]);
    }

    $in = json_body();
    $sets = [];
    $values = [];
    if (array_key_exists('vapid_key', $in)) {
        // Mastodon publishes its key with "=" padding; the signature header and the app drop it.
        // Store the unpadded form so every comparison sees the same text.
        $key = is_string($in['vapid_key']) ? rtrim(strtr($in['vapid_key'], '+/', '-_'), '=') : $in['vapid_key'];
        if (!valid_vapid_key($key)) {
            fail(400, 'vapid_key must be a base64url P-256 public key');
        }
        $sets[] = 'vapid_key = ?';
        $values[] = $key;
    }
    if (array_key_exists('device_token', $in)) {
        $env = $in['environment'] ?? 'production';
        if (!valid_device_token($in['device_token']) || !in_array($env, ['production', 'sandbox'], true)) {
            fail(400, 'a hex device_token and an environment of production or sandbox are required');
        }
        array_push($sets, 'device_token = ?', 'env = ?');
        array_push($values, strtolower($in['device_token']), $env);
    }
    if (!$sets) {
        fail(400, 'nothing to update');
    }
    $values[] = $m[1];
    db()->prepare('UPDATE devices SET ' . implode(', ', $sets) . ' WHERE id = ?')->execute($values);
    respond(200, ['ok' => true]);
}

if (preg_match('#^/push/([0-9a-f]{32})$#', $path, $m)) {
    if ($method !== 'POST') {
        fail(405, 'method not allowed');
    }
    $id = $m[1];
    $stmt = db()->prepare('SELECT device_token, env, vapid_key FROM devices WHERE id = ?');
    $stmt->execute([$id]);
    $device = $stmt->fetch(PDO::FETCH_ASSOC);
    if (!$device) {
        fail(404, 'unknown subscription');           // Mastodon deletes its subscription on 404 or 410
    }
    // Only the Mastodon server this phone subscribed to may trigger a push. One answer for every
    // way of failing, so a caller learns nothing about why.
    if (($config['require_vapid'] ?? true) && !vapid_ok($device['vapid_key'])) {
        fail(403, 'not authorized');
    }
    if (!allow("push:$id", 1200, 3600)) {
        fail(429, 'too many notifications');
    }

    $encrypted = read_body(16384);
    if ($encrypted === false) {
        fail(413, 'body too large');
    }
    if ($encrypted === '') {
        fail(400, 'empty body');
    }

    // "p" carries the encrypted bytes for the app's notification extension to decrypt. If they won't
    // fit in Apple's 4 KB limit, a plain "New notification" alert goes out instead.
    $payload = [
        'aps' => ['alert' => ['title' => 'Voxodon', 'body' => 'New notification'], 'mutable-content' => 1],
        'p' => b64url($encrypted),
    ];
    $json = json_encode($payload, JSON_UNESCAPED_SLASHES);
    if (strlen($json) > 4000) {
        unset($payload['p']);
        $payload['aps']['mutable-content'] = 0;
        $json = json_encode($payload, JSON_UNESCAPED_SLASHES);
    }
    $ttl = max(60, min(86400, (int) ($_SERVER['HTTP_TTL'] ?? 86400)));

    try {
        [$status, $reason] = send_to_apns($device['device_token'], $device['env'], $json, $ttl);
    } catch (Throwable $e) {
        error_log('voxodon-relay: ' . get_class($e));
        fail(503, 'could not reach Apple');
    }

    if ($status === 200) {
        respond(201);
    }
    // The phone no longer wants these (app deleted, token retired): forget it and tell Mastodon to stop.
    if ($status === 410 || ($status === 400 && in_array($reason, ['BadDeviceToken', 'DeviceTokenNotForTopic'], true))) {
        db()->prepare('DELETE FROM devices WHERE id = ?')->execute([$id]);
        fail(410, 'device is gone');
    }
    // Apple's reason code (such as "TopicDisallowed" or "InvalidProviderToken") helps fix a setup
    // problem. It only ever goes to a caller that already passed the signature check above.
    $apns = $status . ' ' . preg_replace('/[^A-Za-z]/', '', $reason);
    error_log("voxodon-relay: apns answered $apns");
    respond(503, ['error' => 'push could not be delivered right now', 'apns' => $apns]);   // Mastodon retries on 5xx
}

fail(404, 'not found');
