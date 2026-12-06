# Keep Rust and compatibility vectors in the IronLion repo

Place the Rust crate and shared compatibility vectors alongside Ruby and
PostgreSQL so a format change and its cross-back-end tests can land in one PR.
Co-location does not couple the Rust runtime to Ruby or commit IronLion to
supporting other languages.
