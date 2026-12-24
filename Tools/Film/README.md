# StageLeft demo

The 32-second English and Russian videos in `docs` are 1920 × 1080 at 60 fps. They use a soundtrack and on-screen instructions. No narration.

`Shots.swift` renders the actual StageLeft picker and hover view with three illustrated sample documents. The desktop, cursor and Dock arrangement are staged for the demo. System icons come from the Mac running the renderer. The renderer does not capture the user's desktop.

On a Mac with a graphical session, run these from the project root.

```sh
make film-assets
make film-proof
```

Check the two contact sheets in `build/film` before rendering. The `*-web-*.jpg` files are the gallery examples. Keep their 1440 × 900 coordinate system in sync with the interactive strip on the website.

```sh
./build/MakeFilm --video
./build/MakeFilm --video --ru
```

The silent movies are `build/film/en-video.mov` and `build/film/ru-video.mov`. To produce an MP4 with sound, supply a 32-second stereo 48 kHz PCM track that you have permission to use as `build/film/track.wav`. The original unmixed track is not bundled.

```sh
./build/MakeFilm
./build/MakeFilm --ru
```

The outputs are `en-master.mp4` and `ru-master.mp4` in the same folder. Move existing video outputs aside before rendering another version. The website loads each localized video only on request.
