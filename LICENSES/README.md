# Licenses

| Path                                                                  | License                                                                                                              | Why                                                                                                 |
| --------------------------------------------------------------------- | -------------------------------------------------------------------------------------------------------------------- | --------------------------------------------------------------------------------------------------- |
| `tests/`                                                              | GNU LGPL 2.1 (`LGPL-2.1.txt`) with the Open CASCADE exception 1.0 (`OCCT-LGPL-exception-1.0.txt`)                    | Python translations of the GTests in Open CASCADE Technology's sources, which are under these terms |
| everything else (`Makefile`, `scripts/`, `pytest.ini`, documentation) | GNU LGPL 2.1 (`../LICENSE`)                                                                                          | The license of this repository                                                                      |

build123d and the packages it depends on are not part of this repository: the `Makefile` clones build123d from GitHub into `sources/` (git-ignored) and installs it and its dependencies unchanged.
