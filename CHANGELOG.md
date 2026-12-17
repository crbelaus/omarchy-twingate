# Changelog

## [3.2.0](https://github.com/crbelaus/omarchy-twingate/compare/v3.1.1...v3.2.0) (2026-12-17)


### Features

* Route all traffic through exit nodes ([8fcc8c9](https://github.com/crbelaus/omarchy-twingate/commit/8fcc8c9b4ccbd26407b3fcd66fed0722af976f3f))

## [3.1.1](https://github.com/crbelaus/omarchy-twingate/compare/v3.1.0...v3.1.1) (2026-12-13)


### Bug Fixes

* Pass Omarchy's strict qmllint and declare the license in the manifest ([6680d24](https://github.com/crbelaus/omarchy-twingate/commit/6680d240a169a875eddf46db52ecb2567eadc5f7))

## [3.1.0](https://github.com/crbelaus/omarchy-twingate/compare/v3.0.0...v3.1.0) (2026-12-13)


### Features

* Scroll only the resource list in the panel ([e2446dc](https://github.com/crbelaus/omarchy-twingate/commit/e2446dcee4c76c61243e39342f662ab994f3a1f0))


### Bug Fixes

* Keep resources and accounts when a poll fails ([06b18f8](https://github.com/crbelaus/omarchy-twingate/commit/06b18f8d7299ecd1525682bfe5e66fa7f611afd4))
* Kill hung twingate commands with timeout ([f17dded](https://github.com/crbelaus/omarchy-twingate/commit/f17dded5cbc1a719e8cc2a1cf1829a1d2354441e))
* Leave background polls out of busy ([e4c6275](https://github.com/crbelaus/omarchy-twingate/commit/e4c62752a0759776ef33ec856914e4855ee7d2df))
* Lock only resources that need authentication ([bde027c](https://github.com/crbelaus/omarchy-twingate/commit/bde027c8ac2c675cee73d609e59a134a362b74f8))
* Qualify color references for Qt 6.12 ([5e94c4e](https://github.com/crbelaus/omarchy-twingate/commit/5e94c4e8ea54a22ccbdd6cb29a91a2cb084eb733))
* Rebuild resource and account rows only when they change ([ded093e](https://github.com/crbelaus/omarchy-twingate/commit/ded093e85a688c913e7ed16d3e88e448167b756f))
* Show errors in red until the next action ([e27d9bb](https://github.com/crbelaus/omarchy-twingate/commit/e27d9bb78e5f949c91863b2c08336ef2b1699efc))
* Stop waiting for a toggle that never completes ([b99b14a](https://github.com/crbelaus/omarchy-twingate/commit/b99b14ae7637befa9b2e122f37faba6e1f90f54e))
* Time out, cancel and stream the login flow ([ebdfbd1](https://github.com/crbelaus/omarchy-twingate/commit/ebdfbd11635faa68c4e835878ec6fbdbacfd900a))


### Performance Improvements

* Poll only the status while the panel is closed ([f5f1018](https://github.com/crbelaus/omarchy-twingate/commit/f5f101818a2f695d029380f4194d32ab752524b4))
