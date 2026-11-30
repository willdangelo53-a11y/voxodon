<?php
// Copy this file to  ~/voxodon-relay/config.php  on your server (one folder ABOVE public_html, so it
// can never be downloaded) and fill in the values from the Apple developer portal.
//
// Put your APNs key file (AuthKey_XXXXXXXXXX.p8) in the same private folder.

return [
    // Apple developer portal > Membership details > Team ID (10 characters)
    'team_id' => 'ABCDE12345',

    // Apple developer portal > Keys > your APNs key > Key ID (10 characters)
    'key_id' => 'ABC123DEFG',

    // Full path to the .p8 file you downloaded, kept OUTSIDE public_html
    'key_file' => '/home/YOUR_CPANEL_USER/voxodon-relay/AuthKey_ABC123DEFG.p8',

    // The app's bundle identifier
    'bundle_id' => 'your.app.bundle.id',

    // Where the relay keeps its small database, also OUTSIDE public_html
    'db_path' => '/home/YOUR_CPANEL_USER/voxodon-relay/relay.sqlite',
];
