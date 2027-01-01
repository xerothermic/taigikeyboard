# sources/

Per-source dictionary inputs discovered by the pipeline. Each `<category>/<key>/`
holds one `config.yaml` + `data/raw/<original>` + the canonical `data/<key>.csv`
that `./run.sh` produces, and a `README.md` on the source's quirks.

Source keys, categories and bits: [`../README.md` § Sources](../README.md#sources-english-key--chinese--category).
URLs, licences and capture dates: [`../docs/SOURCES.md`](../docs/SOURCES.md).

`symspell/` is not a pipeline source: English reference data (the SymSpell
lists of words and word pairs) for the iOS keyboard's English, outside the
categories and with no `config.yaml`, so the pipeline never reads it. Its
`data/raw/` holds the upstream files unchanged, and its `LICENSE` the upstream
licence; see [`symspell/README.md`](symspell/README.md).
