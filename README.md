

# Liquid (Gl)ass
This tweak is incomplete, issues WILL happen.

Nightly builds that contains the bleeding edge changes are available [here](https://github.com/winaviation-tweaks/liquidass/releases/tag/nightly)

## Building

The backboardd component is included as a prebuilt dylib, its source is not part of this repository.

```
Usage: ./release.sh [modern|legacy] [rootless|rootful|roothide] [a1|a2|a3] [c0|c1]

  modern                  iOS 14 and newer
  legacy                  iOS 13

  a1                      arm64-only
  a2                      arm64e-only
  a3                      arm64 and arm64e

  c0                      non-clean build
  c1                      clean build

Examples: 
  Building for iOS 15+, clean: ./release.sh modern rootless a3 c1
  Building for iOS 14, non-clean: ./release.sh modern rootful a3 c0
  Building for iOS 13, arm64e-only and clean: ./release.sh legacy rootful a2 c1
```

Notes:

- For `roothide` to work, you need the Theos roothide fork, run the following command to install it:
`bash -c "$(curl -fsSL https://raw.githubusercontent.com/roothide/theos/master/bin/install-theos)"`

- Building `arm64e` on Linux is not supported unless you get around it somehow.

## Localization

```
Usage: tools/localizations.rb COMMAND [PATH]

  validate                 check localization keys against source
  clean                    remove keys absent from source
  sync                     add missing locale keys using english values
  export-template [PATH]   export active english strings to PATH, or stdout
```

## Donation
I only accept crypto for now, wallet addreses:
```
BTC: bc1qlv830emqsffqslns2e3kglkgcdnlag0nfnyj4k
ETH: 0x6245EF47c749D1b5c2830b145cB943a8aD826bea 
LTC: ltc1q7j6vlgvymxdtwm46u0n22h7m4890cexfp22vfm 
DOGE: D76nuR1HWSymSLhFYYhkfpc4JHg1HjvgWD 
SOL: F1rH3PSMHFHXbGLGQiWXGLRaahfYoVULUwhsvrewM37W
TRX: TVuW2KcYBMcr2VAMhYVqYmoT15N3MbZ8eX 
USDC (Polygon): 0x6245EF47c749D1b5c2830b145cB943a8aD826bea 
USDT (Tron/trc-20): TVuW2KcYBMcr2VAMhYVqYmoT15N3MbZ8eX 
```
Contact me if you don't see your desired cryptocurrency.
