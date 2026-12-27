
Reminder to fetch dart sdk resources - which are `.gitignore` and copied to `web/` first.

```shell
dart run ../../tool/setup_dartpad_assets.dart
flutter build web --wasm --release --base-href "/hsm_studio/"
rsync -a build/web/ ~/src/jtmcdole.github.io/hsm_studio
```
