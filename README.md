# Lamha
An iPhone app that shows a YI IoT (TNP type) camera over home Wi-Fi, or over the internet when away: live picture, two-way sound, turning,
saved places, a patrol that runs while the app is open, recordings on the memory card, and the camera's own settings.
You sign in to YI once so the app can learn your camera's own keys. Your password is not saved (a sign-in key stays in the iPhone's keychain, because a camera
changes its password when it restarts), and at home the video never goes through a server. Away from home it comes through YI's own relay.

Only for cameras you own. Not connected to YI. The connection format was learned from public research, including
[LocalCameraHub](https://github.com/christophermonterocortes-cr/LocalCameraHub), [yi-rtsp](https://github.com/amberdemon/yi-rtsp),
[private_camera](https://github.com/VilimTrakos/private_camera) and [Palant's notes on PPPP](https://palant.info/).
`tools/fake_camera.py` is a pretend camera for tests; its room, ID and keys are made up.
