// The Go archive linked into Aegis Health: the plugins, and nothing of the
// tailnet (that is libtailscale's own, in Aegis Assistant only).
module github.com/jefflaplante/aegis/aegishealth-go

go 1.27.4

require (
	github.com/jefflaplante/aegis-plugin-sdk v0.2.1-0.20261225054902-165c0f97591d
	github.com/jefflaplante/fuel v0.6.2-0.20261225055036-1bb62e16f7a6
	github.com/jefflaplante/reps v0.5.1-0.20261225034304-fd6666b2bf3c
	github.com/jefflaplante/vitals v0.3.2-0.20261225055036-2e5667c7d21c
)

require (
	github.com/dustin/go-humanize v1.1.0 // indirect
	github.com/google/uuid v1.6.0 // indirect
	github.com/mattn/go-isatty v0.0.24 // indirect
	github.com/ncruces/go-strftime v1.1.0 // indirect
	github.com/remyoudompheng/bigfft v0.0.0-20230129092748-24d4a6f8daec // indirect
	golang.org/x/sync v0.25.0 // indirect
	golang.org/x/sys v0.50.0 // indirect
	modernc.org/libc v1.80.1 // indirect
	modernc.org/mathutil v1.7.1 // indirect
	modernc.org/memory v1.12.1 // indirect
	modernc.org/sqlite v1.64.0 // indirect
)
