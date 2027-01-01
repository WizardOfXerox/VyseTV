# The CloudStream engine

This folder is the engine VyseTV runs CloudStream extensions with. It is free software under the
GNU General Public License, version 3 (`LICENSE`), like VyseTV; its source is in VyseTV's own
source, `native/cloudstream`.

- The engine is the `cs3_engine` package of SkyStream (GPL-3.0), changed for VyseTV: links are told
  as they are found, a search for links can be stopped, an extension can be converted ahead of time.
- It uses the extension library of CloudStream (recloudstream, GPL-3.0) and stand-ins adapted from
  its app, marked in their headers.
- `lib` holds the libraries it is built with, each under its own licence (Apache-2.0, MIT, BSD,
  MPL-2.0 or GPL-3.0), named in `native/cloudstream/engine/gradle/libs.versions.toml` or its build
  files.
- On Android all of it is one file, `engine.apk`, which is opened and never installed.
- `runtime` (computers) is a part of Eclipse Temurin's OpenJDK (GPL-2.0 with the Classpath Exception); its
  notices are in `runtime/legal`.
