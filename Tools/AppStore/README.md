# App Store assets

- `frame.swift`: captions the raw 6.9" screenshots in `AppStore/raw` into `AppStore/screenshots`.
- `sounds.swift`: writes Voxodon's sounds as WAV files (same notes as the app) for the preview.
- `endcard.swift`: the App Preview's closing card.
- `preview-frames.txt`: the preview's frames and how long each shows (ffmpeg concat format).

The preview (`AppStore/preview/voxodon-preview.mov`, 886x1920, 30 fps, 29.9 s, AAC 48 kHz) is real app screens,
captured while Voxodon read each post, with narration in Apple's Samantha voice (the voice Voxodon
picks when nothing better is installed) and Voxodon's own sounds, timed to each screen. All people
and posts are made up (`Tools/Screenshots/sample_server.py`).
