# My Blood Native app

A phone app written in [Blood](https://blood-lang.org) that draws real native views. Made with [Blood Native](https://github.com/erkamyaman/blood-native).

```sh
npm start          # scan the QR code with Expo Go, or press i or a
npm test           # runs src/main_tests.blood on this computer, no phone needed
npm run web        # the same app in a browser
npm run doctor     # checks what this computer needs
```

The app is `src/main.blood`. Save it and the phone follows, with its state kept.

Expo Go is enough while you write the app. To build your own app, with your code compiled for the phone:

```sh
npx expo run:ios --configuration Release
npx expo run:android --variant release
```

Pictures go in `assets/`. The name, the icon and the ids are in `app.json`: change `com.example...` before you publish.

`AGENTS.md` tells a coding agent how Blood and this library work. Add your own rules to it.
