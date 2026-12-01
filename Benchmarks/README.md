# Benchmarks

Performance measurements are kept separate from correctness tests. Run release builds on the same Mac, with the same macOS version, power state and input data when comparing results.

~~~
swift run --disable-sandbox -c release ScanBench /path/to/representative-folder
swift run --disable-sandbox -c release TreemapBench
swift run --disable-sandbox -c release SearchBench
~~~

- ScanBench compares the reference scanner with different worker counts and the POSIX path. It checks that each mode returns the same scan signature.
- TreemapBench measures overview layout and zoom-detail layout on a synthetic large directory.
- SearchBench measures index construction and compares selected-type paging with an equivalent parsed query.

The synthetic treemap and search benchmarks default to 30,000 and 100,000 entries respectively; their first argument changes the entry count. Treemap and search report medians across repeated runs. ScanBench reports each selected scanner run. These are measurements, not guarantees. They should not be used to claim superiority over another disk analyser unless that product is tested on the same hardware and dataset.
