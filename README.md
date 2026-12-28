# YTMGlass

An independent iOS interface mod for YouTube Music. The glass mini player follows the resting width of the navigation bar. The preset groups controls, rounds artwork and uses a raspberry accent. Explore comes second and Search comes last when both are enabled.

## Build

The YTMGlass iPhone workflow builds the arm64 library on Ubuntu with Theos. Download the matching artifact and use your own compatible IPA. The app itself and signing credentials are not distributed here.

For local packaging with Python 3.10 or later, run `python Tools/package_glass.py base.ipa YTMGlass.dylib YTMGlass.ipa` and sign the output before installing. The Liquid Glass interface requires iOS 26 or later.

## Credits

Derived from [YTMACE by itzzace](https://github.com/itzzace/ytmace/tree/3c05922) under the [MIT license](LICENSE). See [third-party notices](THIRD_PARTY_NOTICES.md). This project is independent of Google and YouTube.
