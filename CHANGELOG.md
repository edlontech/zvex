# Changelog

## [0.5.0](https://github.com/edlontech/zvex/compare/zvex-v0.5.0-rc.1...zvex-v0.5.0) (2026-12-14)


### ⚠ BREAKING CHANGES

* **index:** quantize :rabitq is only accepted on :ivf_rabitq indexes, and :ivf_rabitq only accepts quantize :rabitq. Query param options (hnsw, ivf, flat, ivf_rabitq, vamana, diskann) with the wrong type now return Invalid.Argument instead of falling back to defaults, and integer radius/scale_factor values are now applied instead of ignored. Collection.schema/1 now reports quantize: :rabitq for :ivf_rabitq indexes and enable_rotate for the other vector indexes.
* **index:** new HNSW/IVF indexes created without m, ef_construction, n_list or n_iters now use zvec's defaults (50, 500, 1024, 10) instead of 16, 200, 128, 10; wrong-type index options and unknown metric/quantize atoms now return Invalid.Argument instead of being ignored.
* source builds (ZVEX_BUILD=1) now require Zig 0.17.0.
* ZVEC_REPO and ZVEC_TAG are removed, and source builds work only on platforms with an upstream zvec SDK (Linux glibc/musl and macOS, x86_64 and arm64).

### Features

* add add_column, drop_column, and alter_column DDL operations ([1cbd6bd](https://github.com/edlontech/zvex/commit/1cbd6bdf26cc6c5afc43a405dfc9771ab83152e3))
* add collection lifecycle NIF functions ([0c54149](https://github.com/edlontech/zvex/commit/0c541492853ae13080a111d0d9e426421eaa0a7a))
* add collection options introspection and schema introspection ([cf0c745](https://github.com/edlontech/zvex/commit/cf0c745b90f03aef825d2b43adcf133272382b89))
* add collection schema builder with validation ([ff1e34c](https://github.com/edlontech/zvex/commit/ff1e34cb511d6bc37f66fdbe6be1890ac6822c6c))
* add collection_query NIF and Zvex.execute delegation ([bb284bf](https://github.com/edlontech/zvex/commit/bb284bfa6c1234e2fbe29f8c5c8400052bf72886))
* add create_index and drop_index DDL operations ([7d3446e](https://github.com/edlontech/zvex/commit/7d3446ef7ead1c5aba94827647e1445d4c66216f))
* add Document CRUD API with integration tests ([c0d1f27](https://github.com/edlontech/zvex/commit/c0d1f27fc32d99e35290fa30c167f2df973a9c8e))
* add Document introspection, mutation, and Inspect protocol ([dca90f6](https://github.com/edlontech/zvex/commit/dca90f6cba3ae62a15717f67558633abec39ba62))
* add Document serialization, memory_usage, and detail_string NIFs ([3bb6ffa](https://github.com/edlontech/zvex/commit/3bb6ffa7b4859a52defe53aa73379a2d23f6a1ff))
* add initialize_with_config NIF for zvec config ([a6b610f](https://github.com/edlontech/zvex/commit/a6b610f33cf8ca7df253a7eb32465bdc67982f84))
* add NIF CRUD functions for document operations ([1cb6253](https://github.com/edlontech/zvex/commit/1cb6253c332775274ce67f3c92f36c77b3644826))
* add sparse vector NIF support for insert and fetch round-trip ([a2d1f86](https://github.com/edlontech/zvex/commit/a2d1f86d952e3c2eb7d827694542112e51ce28fa))
* add sparse vector support to Zvex.Vector ([67a72f7](https://github.com/edlontech/zvex/commit/67a72f7c6e0e35d47220f7dba3bd191057be32a9))
* add Splode error hierarchy with zvec error code mapping ([f216251](https://github.com/edlontech/zvex/commit/f216251c0fdcdd1fc5debeaa1e7cbbb35063e7e6))
* add top-level Zvex API with version, init, shutdown ([ce0a85b](https://github.com/edlontech/zvex/commit/ce0a85bb30aa5ff53f28eb6aa565d099a5992a49))
* add version check and type conversion utilities ([077eb2b](https://github.com/edlontech/zvex/commit/077eb2b8ccae2ec3d9af13870dea73c455389d7e))
* add Zigler NIF bindings for zvec version, init, shutdown ([de6efb0](https://github.com/edlontech/zvex/commit/de6efb0707eec6df44fd4f733886f0f4cb3a0145))
* add zvec submodule and elixir_make build pipeline ([db4d719](https://github.com/edlontech/zvex/commit/db4d7199fad062943adbfb5c651ae33a51c4760b))
* add Zvex.Config builder with Zoi validation ([b19b1a2](https://github.com/edlontech/zvex/commit/b19b1a2548d34cab2a352ec083ce72864ef1c8a8))
* add Zvex.Document struct with builder, validation, and NIF marshaling ([b0a384f](https://github.com/edlontech/zvex/commit/b0a384fdedbd974e5a5595e27e8b6c8f478302cc))
* add Zvex.Query builder and Zvex.Query.Result struct ([5a86cc3](https://github.com/edlontech/zvex/commit/5a86cc3c02f1180cef12d0eccf69fa60d79e9e35))
* add Zvex.Vector pure Elixir vector packing module ([583ddc5](https://github.com/edlontech/zvex/commit/583ddc5cad8a8e2a0ec0371aa53417b2729dd732))
* Added Inspect to structures ([603584e](https://github.com/edlontech/zvex/commit/603584ed21882a26485851bf4fef59ff8246d496))
* build the NIF with zigler 0.17 and Zig 0.17 ([350fab9](https://github.com/edlontech/zvex/commit/350fab9bb320ad50e6a460fb5e0d12b436d98495))
* **collection:** add stream!/2 for snapshot scans ([f51e6b2](https://github.com/edlontech/zvex/commit/f51e6b20d57afc0d44c641ca0870b92347001dab))
* **config:** add fts_brute_force_by_keys_ratio ([ef500dd](https://github.com/edlontech/zvex/commit/ef500dd5a3b694ece83471709cfebc93cc7cb47c))
* **config:** support file logging ([b19315d](https://github.com/edlontech/zvex/commit/b19315dff61b33f0f0bcaa309af7ce4e34c8c3d7))
* **document:** support numeric arrays and round-trip serialization metadata ([63af781](https://github.com/edlontech/zvex/commit/63af78177aa6cf6b5e55d63b06a43bb07ce39b27))
* **document:** support string array round trips and field introspection ([291f02c](https://github.com/edlontech/zvex/commit/291f02c0241378ca4b4087f6789d0a35e5f6a58c))
* Implement Collection Lifecycle ([70d110a](https://github.com/edlontech/zvex/commit/70d110a386055dd7529778d0e0ebf0b31735562f))
* Improving pre-compiled flow ([5be5fa1](https://github.com/edlontech/zvex/commit/5be5fa12177097a0f3b464ff742ecaca029e3a59))
* **index:** add IVF-RaBitQ, Vamana and DiskANN index types ([c0681b6](https://github.com/edlontech/zvex/commit/c0681b6b5e2d4e800310ab6fe67f277e725e518d))
* **index:** add PQ quantizer and enable_rotate ([e2c25c6](https://github.com/edlontech/zvex/commit/e2c25c640f6d5502886736c121a1808a52936936))
* **index:** use zvec's default vector index params and reject bad option types ([84cb95b](https://github.com/edlontech/zvex/commit/84cb95baeb19892896ed954d91f57de572f7da71))
* **native:** add document iterator resource and block close while iterators are open ([abee06e](https://github.com/edlontech/zvex/commit/abee06e9ccc37c6f5834fc96dceb001231368189))
* **native:** pin zvec 0.7 and adapt fetch ([2b6981c](https://github.com/edlontech/zvex/commit/2b6981cd77b21d20c792557697033437bdc06c17))
* **query:** add full-text search ([536e3a5](https://github.com/edlontech/zvex/commit/536e3a599f0c25b056b8f4e09633e6ceeb6644ba))
* **query:** add group-by vector search ([89f4c88](https://github.com/edlontech/zvex/commit/89f4c88303c41be49af47599cb873e3d00660b4f))
* **query:** add ivf_rabitq, vamana and diskann query params ([3bea149](https://github.com/edlontech/zvex/commit/3bea149c60633507ecc82c53182d69997a68097d))
* **query:** add multi-vector search with RRF and weighted rerank ([fed11f6](https://github.com/edlontech/zvex/commit/fed11f61f5efae6df65e67bc0cca940bdbd8413b))
* **query:** add text sub-queries for hybrid search ([f7a8d37](https://github.com/edlontech/zvex/commit/f7a8d376b1ccbc98e369ae997a8feda1f8f09bf3))
* **query:** add Zvex.GroupByQuery builder ([38a7aa0](https://github.com/edlontech/zvex/commit/38a7aa01eeac55e19c6e81016b197c92abc14dba))
* **query:** add Zvex.MultiQuery builder ([0150592](https://github.com/edlontech/zvex/commit/0150592bceb4fb82386b42d42d4ebd0264ab62af))
* **query:** add Zvex.MultiQuery.SubQuery builder ([f5869b7](https://github.com/edlontech/zvex/commit/f5869b7720f37f48da933c38598bf1145a2f1df1))
* **schema:** add fts index type ([c51975b](https://github.com/edlontech/zvex/commit/c51975bd63de40c67aaea7796d93dafdabb1a083))
* **schema:** add immutable edits, field introspection and native validation ([9f1684e](https://github.com/edlontech/zvex/commit/9f1684ec2dce505072ff3af44231e764b4cb61e2))
* Support Windows source build under MSYS2/MinGW ([27f7071](https://github.com/edlontech/zvex/commit/27f70713aa712cea9555903672da58b427b78412))
* Updated ZVec to 0.4.0 ([a1a7cd8](https://github.com/edlontech/zvex/commit/a1a7cd8ec70d0b1d770297546e00d03a414516ec))
* upgrade to zvec 0.9.0 using the upstream prebuilt SDK ([6ed8500](https://github.com/edlontech/zvex/commit/6ed8500af4739804582a12b8f6055b9546870783))
* use zigler_precompiled from Hex ([20778f5](https://github.com/edlontech/zvex/commit/20778f5501b2277853145c4532ff21f81015bcf8))
* vendor zigler_precompiled to enable Hex release ([91630ae](https://github.com/edlontech/zvex/commit/91630ae6fed8651a9ce6d4453cffda15c689045c))
* wire Zvex.initialize/1 to accept Config struct ([bb39218](https://github.com/edlontech/zvex/commit/bb3921803badff995ef7431fe3c0d3733db5ba8d))


### Bug Fixes

* add rpath handling and force rebuild for zvec ([3ee6652](https://github.com/edlontech/zvex/commit/3ee6652099c3af6367891617c205f87405fc7abc))
* Added support for precompiled windows .dll ([ccd5216](https://github.com/edlontech/zvex/commit/ccd52160227c707578c4cc43ef9667c574059223))
* allow source builds on Intel macOS and Linux musl ([445ae41](https://github.com/edlontech/zvex/commit/445ae411de806325e066df6746112d8cd4cfc6df))
* atomic closed flag and null-check collection options ([2d4ec7b](https://github.com/edlontech/zvex/commit/2d4ec7bf22305d6b22d71edea116dc41f024503a))
* **check:** remove stale locks and serialize native checks ([f301ab1](https://github.com/edlontech/zvex/commit/f301ab1457ab14bf8aeae259360912f53ec121f8))
* Cleaned up old ZVec build ([81d583e](https://github.com/edlontech/zvex/commit/81d583e34a9faffd10014ada709b5a0f13ff7bc5))
* **document:** decode binary fields by schema type without truncation ([882d512](https://github.com/edlontech/zvex/commit/882d5128d946496174b0795dfa6ba249738ce253))
* Don't keep triggering the zvec rebuild if not needed ([2688cee](https://github.com/edlontech/zvex/commit/2688cee029df3d75684cf47674b6f17767abb9f8))
* Dropped windows support for now, zigler issue ([fe12d54](https://github.com/edlontech/zvex/commit/fe12d54b9513267f9c965009675f4d2487a70dfb))
* Fixed linux compilation, we need to use baseline arch or the nif can bonk in some linux versions ([b85d0bd](https://github.com/edlontech/zvex/commit/b85d0bd0717f638abb7592f3b34b7007de334682))
* Fixed precompiled_url check ([652ca0f](https://github.com/edlontech/zvex/commit/652ca0f836849a636984e36624a4b2489a3ea59e))
* Fixed Zvec build when including this library ([1f20f3f](https://github.com/edlontech/zvex/commit/1f20f3fd6919648f6f1ba8b8bbffa46e71b7c7ce))
* Fixing checks ([0872863](https://github.com/edlontech/zvex/commit/087286315b380aa78987b71b25488cf533a85a22))
* Fixing download of pre-compiled Zvec ([58fa559](https://github.com/edlontech/zvex/commit/58fa559f6e0564054c2649d5d0f1b05fd470d9cf))
* **fts:** bound fts ratio and reject NUL bytes in filter names ([c499155](https://github.com/edlontech/zvex/commit/c49915511834cb5d535027de73f1eb137872a91c))
* Harden NIF against use-after-close, silent rejections, and out-of-range vector values ([c952d84](https://github.com/edlontech/zvex/commit/c952d84f6067c23245d9d171fe25cc7945fde57d))
* harden NIF layer against double-free, null derefs, and panics ([90b3e55](https://github.com/edlontech/zvex/commit/90b3e5553e81b6b6f76eeed940babb4ed11efea6))
* **index:** reject mismatched quantizers and unknown pq keys ([8b9420b](https://github.com/edlontech/zvex/commit/8b9420b48753ee848132d7036e91271b990e01be))
* **native:** free the pointer slot of an empty PkArray ([d90e634](https://github.com/edlontech/zvex/commit/d90e634b5f1abbc2393340d64e3d62db5b0d1390))
* **native:** reject malformed params, include flags and output fields in queries ([6cb85df](https://github.com/edlontech/zvex/commit/6cb85df98c837def5dfd7182ec268fae13e28d9e))
* **native:** reject NUL bytes in keys and field names, report unreadable docs ([51a451b](https://github.com/edlontech/zvex/commit/51a451b7da721470bd45e29e5f14d6ed1641cfd1))
* **query:** default hnsw ef to 300 so optimized HNSW indexes accept params ([53c1a49](https://github.com/edlontech/zvex/commit/53c1a494156f98c043e3cab1eee8661a1d3a4bbe))
* **query:** send real FLAT query params from flat/2 ([b5b2305](https://github.com/edlontech/zvex/commit/b5b2305da5ed36b07b9368c8638493bf7a977727))
* remove closed field and collection_close NIF to eliminate double-free race ([0cbe64c](https://github.com/edlontech/zvex/commit/0cbe64c6d7d767d3d5339e76c8999cb091cf495f))
* Skip elixir_make on precompiled path ([53d2623](https://github.com/edlontech/zvex/commit/53d2623c4d16d7944b3dce81599bb0905472d353))
* Update CVE dependencies ([7e14e83](https://github.com/edlontech/zvex/commit/7e14e83d145710c2cebf5b67a01ab218626960e4))
* work around Query.flat() segfault by using HNSW linear scan ([3c7b816](https://github.com/edlontech/zvex/commit/3c7b8160e2ef5b00bc5e0c9aba6a4cd0135d7afc))


### Performance Improvements

* Added benchee for performance analysis ([b4dcaa1](https://github.com/edlontech/zvex/commit/b4dcaa10fb2cc1add7daa0fb922b3654efaff01c))


### Miscellaneous Chores

* promote zvex 0.5.0-rc.1 to stable ([#16](https://github.com/edlontech/zvex/issues/16)) ([c7e073d](https://github.com/edlontech/zvex/commit/c7e073d96ac8b590f14b98ca9db8e501958945f1))

## [0.5.0-rc.1](https://github.com/edlontech/zvex/compare/zvex-v0.5.0-rc.0...zvex-v0.5.0-rc.1) (2026-12-14)


### ⚠ BREAKING CHANGES

* **index:** quantize :rabitq is only accepted on :ivf_rabitq indexes, and :ivf_rabitq only accepts quantize :rabitq. Query param options (hnsw, ivf, flat, ivf_rabitq, vamana, diskann) with the wrong type now return Invalid.Argument instead of falling back to defaults, and integer radius/scale_factor values are now applied instead of ignored. Collection.schema/1 now reports quantize: :rabitq for :ivf_rabitq indexes and enable_rotate for the other vector indexes.
* **index:** new HNSW/IVF indexes created without m, ef_construction, n_list or n_iters now use zvec's defaults (50, 500, 1024, 10) instead of 16, 200, 128, 10; wrong-type index options and unknown metric/quantize atoms now return Invalid.Argument instead of being ignored.

### Features

* **collection:** add stream!/2 for snapshot scans ([f51e6b2](https://github.com/edlontech/zvex/commit/f51e6b20d57afc0d44c641ca0870b92347001dab))
* **config:** add fts_brute_force_by_keys_ratio ([ef500dd](https://github.com/edlontech/zvex/commit/ef500dd5a3b694ece83471709cfebc93cc7cb47c))
* **config:** support file logging ([b19315d](https://github.com/edlontech/zvex/commit/b19315dff61b33f0f0bcaa309af7ce4e34c8c3d7))
* **document:** support numeric arrays and round-trip serialization metadata ([63af781](https://github.com/edlontech/zvex/commit/63af78177aa6cf6b5e55d63b06a43bb07ce39b27))
* **document:** support string array round trips and field introspection ([291f02c](https://github.com/edlontech/zvex/commit/291f02c0241378ca4b4087f6789d0a35e5f6a58c))
* **index:** add IVF-RaBitQ, Vamana and DiskANN index types ([c0681b6](https://github.com/edlontech/zvex/commit/c0681b6b5e2d4e800310ab6fe67f277e725e518d))
* **index:** add PQ quantizer and enable_rotate ([e2c25c6](https://github.com/edlontech/zvex/commit/e2c25c640f6d5502886736c121a1808a52936936))
* **index:** use zvec's default vector index params and reject bad option types ([84cb95b](https://github.com/edlontech/zvex/commit/84cb95baeb19892896ed954d91f57de572f7da71))
* **native:** add document iterator resource and block close while iterators are open ([abee06e](https://github.com/edlontech/zvex/commit/abee06e9ccc37c6f5834fc96dceb001231368189))
* **query:** add full-text search ([536e3a5](https://github.com/edlontech/zvex/commit/536e3a599f0c25b056b8f4e09633e6ceeb6644ba))
* **query:** add group-by vector search ([89f4c88](https://github.com/edlontech/zvex/commit/89f4c88303c41be49af47599cb873e3d00660b4f))
* **query:** add ivf_rabitq, vamana and diskann query params ([3bea149](https://github.com/edlontech/zvex/commit/3bea149c60633507ecc82c53182d69997a68097d))
* **query:** add text sub-queries for hybrid search ([f7a8d37](https://github.com/edlontech/zvex/commit/f7a8d376b1ccbc98e369ae997a8feda1f8f09bf3))
* **query:** add Zvex.GroupByQuery builder ([38a7aa0](https://github.com/edlontech/zvex/commit/38a7aa01eeac55e19c6e81016b197c92abc14dba))
* **schema:** add fts index type ([c51975b](https://github.com/edlontech/zvex/commit/c51975bd63de40c67aaea7796d93dafdabb1a083))
* **schema:** add immutable edits, field introspection and native validation ([9f1684e](https://github.com/edlontech/zvex/commit/9f1684ec2dce505072ff3af44231e764b4cb61e2))


### Bug Fixes

* **document:** decode binary fields by schema type without truncation ([882d512](https://github.com/edlontech/zvex/commit/882d5128d946496174b0795dfa6ba249738ce253))
* **fts:** bound fts ratio and reject NUL bytes in filter names ([c499155](https://github.com/edlontech/zvex/commit/c49915511834cb5d535027de73f1eb137872a91c))
* **index:** reject mismatched quantizers and unknown pq keys ([8b9420b](https://github.com/edlontech/zvex/commit/8b9420b48753ee848132d7036e91271b990e01be))
* **native:** reject malformed params, include flags and output fields in queries ([6cb85df](https://github.com/edlontech/zvex/commit/6cb85df98c837def5dfd7182ec268fae13e28d9e))
* **native:** reject NUL bytes in keys and field names, report unreadable docs ([51a451b](https://github.com/edlontech/zvex/commit/51a451b7da721470bd45e29e5f14d6ed1641cfd1))
* **query:** default hnsw ef to 300 so optimized HNSW indexes accept params ([53c1a49](https://github.com/edlontech/zvex/commit/53c1a494156f98c043e3cab1eee8661a1d3a4bbe))
* **query:** send real FLAT query params from flat/2 ([b5b2305](https://github.com/edlontech/zvex/commit/b5b2305da5ed36b07b9368c8638493bf7a977727))

## [0.5.0-rc.0](https://github.com/edlontech/zvex/compare/zvex-v0.4.8...zvex-v0.5.0-rc.0) (2026-12-09)


### ⚠ BREAKING CHANGES

* source builds (ZVEX_BUILD=1) now require Zig 0.17.0.
* ZVEC_REPO and ZVEC_TAG are removed, and source builds work only on platforms with an upstream zvec SDK (Linux glibc/musl and macOS, x86_64 and arm64).

### Features

* build the NIF with zigler 0.17 and Zig 0.17 ([350fab9](https://github.com/edlontech/zvex/commit/350fab9bb320ad50e6a460fb5e0d12b436d98495))
* **native:** pin zvec 0.7 and adapt fetch ([2b6981c](https://github.com/edlontech/zvex/commit/2b6981cd77b21d20c792557697033437bdc06c17))
* **query:** add multi-vector search with RRF and weighted rerank ([fed11f6](https://github.com/edlontech/zvex/commit/fed11f61f5efae6df65e67bc0cca940bdbd8413b))
* **query:** add Zvex.MultiQuery builder ([0150592](https://github.com/edlontech/zvex/commit/0150592bceb4fb82386b42d42d4ebd0264ab62af))
* **query:** add Zvex.MultiQuery.SubQuery builder ([f5869b7](https://github.com/edlontech/zvex/commit/f5869b7720f37f48da933c38598bf1145a2f1df1))
* upgrade to zvec 0.9.0 using the upstream prebuilt SDK ([6ed8500](https://github.com/edlontech/zvex/commit/6ed8500af4739804582a12b8f6055b9546870783))
* use zigler_precompiled from Hex ([20778f5](https://github.com/edlontech/zvex/commit/20778f5501b2277853145c4532ff21f81015bcf8))


### Bug Fixes

* allow source builds on Intel macOS and Linux musl ([445ae41](https://github.com/edlontech/zvex/commit/445ae411de806325e066df6746112d8cd4cfc6df))
* **check:** remove stale locks and serialize native checks ([f301ab1](https://github.com/edlontech/zvex/commit/f301ab1457ab14bf8aeae259360912f53ec121f8))
* **native:** free the pointer slot of an empty PkArray ([d90e634](https://github.com/edlontech/zvex/commit/d90e634b5f1abbc2393340d64e3d62db5b0d1390))

## [0.4.8](https://github.com/edlontech/zvex/compare/zvex-v0.4.7...zvex-v0.4.8) (2026-05-19)


### Bug Fixes

* Fixed linux compilation, we need to use baseline arch or the nif can bonk in some linux versions ([b85d0bd](https://github.com/edlontech/zvex/commit/b85d0bd0717f638abb7592f3b34b7007de334682))

## [0.4.7](https://github.com/edlontech/zvex/compare/zvex-v0.4.6...zvex-v0.4.7) (2026-05-19)


### Bug Fixes

* Dropped windows support for now, zigler issue ([fe12d54](https://github.com/edlontech/zvex/commit/fe12d54b9513267f9c965009675f4d2487a70dfb))

## [0.4.6](https://github.com/edlontech/zvex/compare/zvex-v0.4.5...zvex-v0.4.6) (2026-05-19)


### Bug Fixes

* Added support for precompiled windows .dll ([ccd5216](https://github.com/edlontech/zvex/commit/ccd52160227c707578c4cc43ef9667c574059223))

## [0.4.5](https://github.com/edlontech/zvex/compare/zvex-v0.4.4...zvex-v0.4.5) (2026-05-18)


### Bug Fixes

* Skip elixir_make on precompiled path ([53d2623](https://github.com/edlontech/zvex/commit/53d2623c4d16d7944b3dce81599bb0905472d353))

## [0.4.4](https://github.com/edlontech/zvex/compare/zvex-v0.4.3...zvex-v0.4.4) (2026-05-18)


### Bug Fixes

* Fixed precompiled_url check ([652ca0f](https://github.com/edlontech/zvex/commit/652ca0f836849a636984e36624a4b2489a3ea59e))

## [0.4.3](https://github.com/edlontech/zvex/compare/zvex-v0.4.2...zvex-v0.4.3) (2026-05-18)


### Bug Fixes

* Cleaned up old ZVec build ([81d583e](https://github.com/edlontech/zvex/commit/81d583e34a9faffd10014ada709b5a0f13ff7bc5))
* Don't keep triggering the zvec rebuild if not needed ([2688cee](https://github.com/edlontech/zvex/commit/2688cee029df3d75684cf47674b6f17767abb9f8))

## [0.4.2](https://github.com/edlontech/zvex/compare/zvex-v0.4.1...zvex-v0.4.2) (2026-05-18)


### Features

* Improving pre-compiled flow ([5be5fa1](https://github.com/edlontech/zvex/commit/5be5fa12177097a0f3b464ff742ecaca029e3a59))
* vendor zigler_precompiled to enable Hex release ([91630ae](https://github.com/edlontech/zvex/commit/91630ae6fed8651a9ce6d4453cffda15c689045c))


### Bug Fixes

* Fixing checks ([0872863](https://github.com/edlontech/zvex/commit/087286315b380aa78987b71b25488cf533a85a22))

## [0.4.1](https://github.com/edlontech/zvex/compare/zvex-v0.4.0...zvex-v0.4.1) (2026-05-13)


### Features

* Support Windows source build under MSYS2/MinGW ([27f7071](https://github.com/edlontech/zvex/commit/27f70713aa712cea9555903672da58b427b78412))


### Bug Fixes

* Fixed Zvec build when including this library ([1f20f3f](https://github.com/edlontech/zvex/commit/1f20f3fd6919648f6f1ba8b8bbffa46e71b7c7ce))

## [0.4.0](https://github.com/edlontech/zvex/compare/zvex-v0.1.0...zvex-v0.4.0) (2026-05-13)


### Features

* add add_column, drop_column, and alter_column DDL operations ([1cbd6bd](https://github.com/edlontech/zvex/commit/1cbd6bdf26cc6c5afc43a405dfc9771ab83152e3))
* add collection lifecycle NIF functions ([0c54149](https://github.com/edlontech/zvex/commit/0c541492853ae13080a111d0d9e426421eaa0a7a))
* add collection options introspection and schema introspection ([cf0c745](https://github.com/edlontech/zvex/commit/cf0c745b90f03aef825d2b43adcf133272382b89))
* add collection schema builder with validation ([ff1e34c](https://github.com/edlontech/zvex/commit/ff1e34cb511d6bc37f66fdbe6be1890ac6822c6c))
* add collection_query NIF and Zvex.execute delegation ([bb284bf](https://github.com/edlontech/zvex/commit/bb284bfa6c1234e2fbe29f8c5c8400052bf72886))
* add create_index and drop_index DDL operations ([7d3446e](https://github.com/edlontech/zvex/commit/7d3446ef7ead1c5aba94827647e1445d4c66216f))
* add Document CRUD API with integration tests ([c0d1f27](https://github.com/edlontech/zvex/commit/c0d1f27fc32d99e35290fa30c167f2df973a9c8e))
* add Document introspection, mutation, and Inspect protocol ([dca90f6](https://github.com/edlontech/zvex/commit/dca90f6cba3ae62a15717f67558633abec39ba62))
* add Document serialization, memory_usage, and detail_string NIFs ([3bb6ffa](https://github.com/edlontech/zvex/commit/3bb6ffa7b4859a52defe53aa73379a2d23f6a1ff))
* add initialize_with_config NIF for zvec config ([a6b610f](https://github.com/edlontech/zvex/commit/a6b610f33cf8ca7df253a7eb32465bdc67982f84))
* add NIF CRUD functions for document operations ([1cb6253](https://github.com/edlontech/zvex/commit/1cb6253c332775274ce67f3c92f36c77b3644826))
* add sparse vector NIF support for insert and fetch round-trip ([a2d1f86](https://github.com/edlontech/zvex/commit/a2d1f86d952e3c2eb7d827694542112e51ce28fa))
* add sparse vector support to Zvex.Vector ([67a72f7](https://github.com/edlontech/zvex/commit/67a72f7c6e0e35d47220f7dba3bd191057be32a9))
* add Splode error hierarchy with zvec error code mapping ([f216251](https://github.com/edlontech/zvex/commit/f216251c0fdcdd1fc5debeaa1e7cbbb35063e7e6))
* add top-level Zvex API with version, init, shutdown ([ce0a85b](https://github.com/edlontech/zvex/commit/ce0a85bb30aa5ff53f28eb6aa565d099a5992a49))
* add version check and type conversion utilities ([077eb2b](https://github.com/edlontech/zvex/commit/077eb2b8ccae2ec3d9af13870dea73c455389d7e))
* add Zigler NIF bindings for zvec version, init, shutdown ([de6efb0](https://github.com/edlontech/zvex/commit/de6efb0707eec6df44fd4f733886f0f4cb3a0145))
* add zvec submodule and elixir_make build pipeline ([db4d719](https://github.com/edlontech/zvex/commit/db4d7199fad062943adbfb5c651ae33a51c4760b))
* add Zvex.Config builder with Zoi validation ([b19b1a2](https://github.com/edlontech/zvex/commit/b19b1a2548d34cab2a352ec083ce72864ef1c8a8))
* add Zvex.Document struct with builder, validation, and NIF marshaling ([b0a384f](https://github.com/edlontech/zvex/commit/b0a384fdedbd974e5a5595e27e8b6c8f478302cc))
* add Zvex.Query builder and Zvex.Query.Result struct ([5a86cc3](https://github.com/edlontech/zvex/commit/5a86cc3c02f1180cef12d0eccf69fa60d79e9e35))
* add Zvex.Vector pure Elixir vector packing module ([583ddc5](https://github.com/edlontech/zvex/commit/583ddc5cad8a8e2a0ec0371aa53417b2729dd732))
* Added Inspect to structures ([603584e](https://github.com/edlontech/zvex/commit/603584ed21882a26485851bf4fef59ff8246d496))
* Implement Collection Lifecycle ([70d110a](https://github.com/edlontech/zvex/commit/70d110a386055dd7529778d0e0ebf0b31735562f))
* Updated ZVec to 0.4.0 ([a1a7cd8](https://github.com/edlontech/zvex/commit/a1a7cd8ec70d0b1d770297546e00d03a414516ec))
* wire Zvex.initialize/1 to accept Config struct ([bb39218](https://github.com/edlontech/zvex/commit/bb3921803badff995ef7431fe3c0d3733db5ba8d))


### Bug Fixes

* add rpath handling and force rebuild for zvec ([3ee6652](https://github.com/edlontech/zvex/commit/3ee6652099c3af6367891617c205f87405fc7abc))
* atomic closed flag and null-check collection options ([2d4ec7b](https://github.com/edlontech/zvex/commit/2d4ec7bf22305d6b22d71edea116dc41f024503a))
* Fixing download of pre-compiled Zvec ([58fa559](https://github.com/edlontech/zvex/commit/58fa559f6e0564054c2649d5d0f1b05fd470d9cf))
* Harden NIF against use-after-close, silent rejections, and out-of-range vector values ([c952d84](https://github.com/edlontech/zvex/commit/c952d84f6067c23245d9d171fe25cc7945fde57d))
* harden NIF layer against double-free, null derefs, and panics ([90b3e55](https://github.com/edlontech/zvex/commit/90b3e5553e81b6b6f76eeed940babb4ed11efea6))
* remove closed field and collection_close NIF to eliminate double-free race ([0cbe64c](https://github.com/edlontech/zvex/commit/0cbe64c6d7d767d3d5339e76c8999cb091cf495f))
* Update CVE dependencies ([7e14e83](https://github.com/edlontech/zvex/commit/7e14e83d145710c2cebf5b67a01ab218626960e4))
* work around Query.flat() segfault by using HNSW linear scan ([3c7b816](https://github.com/edlontech/zvex/commit/3c7b8160e2ef5b00bc5e0c9aba6a4cd0135d7afc))


### Performance Improvements

* Added benchee for performance analysis ([b4dcaa1](https://github.com/edlontech/zvex/commit/b4dcaa10fb2cc1add7daa0fb922b3654efaff01c))
