# Curator

An iPhone app that finds the photos in your library that go together, and puts them in an order worth posting. Everything is measured on the phone.

## How photos are compared

| Signal | How | From |
|---|---|---|
| Color | Five-color palette by k-means in OKLab, compared with relaxed earth mover's distance | `CuratorCore` |
| Edit | Black and white points, contrast, saturation, and the tint of shadows and highlights | `CuratorCore` |
| Content | Image feature prints, compared by cosine | Apple Vision |
| Subject, quality, faces, crop | Classification, aesthetics score, face and saliency detection | Apple Vision |
| Moment | Capture time | Photos |

The scan has two passes. The first takes color, edit and date from the tiny thumbnails Photos keeps ready, which is enough for most sets. The second runs two models on each photo. Labels, faces and crops wait until a photo is in a set. Results are added to a log every few seconds, so closing the app loses nothing. Albums, favorites, star ratings, dates and places come straight from PhotoKit. Trips and people are worked out on the phone, because Apple doesn't share its own.

A set grows from one photo. Each addition has to match everything chosen so far without repeating it, and near-duplicates are removed first. Someone can pick up to six photos to start from. At most about a third comes from one afternoon if there's anything else as good. The order starts with the strongest photo, then takes the smoothest path through color and light. A Story is different: photos don't have to match. It takes a trip or a month, picks good photos that are unlike each other from every part of it, and keeps them in order. "Copy look" gives every photo the tones and tints of one of them, in the spirit of Reinhard's color transfer (2001), in OKLab.

`ContentPrint` takes any model's numbers. Other on-device models we looked at:

| Model | License | Can ship in a paid app |
|---|---|---|
| Apple Vision feature print | Part of iOS | Yes, and adds nothing to the download |
| TinyCLIP 40M/19M | MIT | Yes. Used here to match phrases to photos, about 62 MB |
| DINOv2 small | Apache 2.0 | Yes. Best next step for image-to-image likeness |
| SigLIP 2 base | Apache 2.0 | Yes. Bigger and more exact than TinyCLIP |
| MobileCLIP, MobileCLIP2 | Weights for research only | No |

## iPhone Duo

Built with the iOS 27.2 SDK. Layouts go by the space they get, never by the device. Wide pages split into two panes at the hinge with `ArrangementView` (iOS 27.1), grids keep the fold between columns, no button crosses it, and a page's state outlives folding. `tools/mac_session.sh` photographs every pose.

## The editor

`App/Editor`. Five tools over one set: Arrange (a board that always fits, so a drag starts at once), Crop, Style, Caption and Songs. The engine side is in `Look.swift` and `Plan.swift`. Black, steel gray, hairlines and one signal color, after Anduril's published style.

## Asking in words

"Rainy France" is taken apart. Places are looked up in an atlas inside the app (GeoNames, CC BY 4.0), and dates and times come from the photo. Those have to be right. What's left, "rainy", goes to TinyCLIP, which scores every photo against the phrase, and Apple's labels back it up. Colors and light are measured. "Without people" rules photos out, "last weekend" is worked out from today's date, and a word that isn't one is corrected if it's a single slip away. When nothing clearly shows the subject, Curator says so and offers the closest photos.

## Building

`BUNDLE_ID=com.example.curator TEAM_ID= xcodegen`, then open `Curator.xcodeproj`. `swift test --package-path CuratorCore` runs the engine's tests on a Mac or Linux.

One Mac does all the rest, in one session: `tools/mac_session.sh`. It's started from the repository that holds the App Store Connect key. Put `[testflight]` in a commit message to upload that commit once its tests pass. The pictures in `Samples/` are drawn by `tools/make_samples.py`.
