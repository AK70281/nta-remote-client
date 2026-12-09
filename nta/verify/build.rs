// Copies the custom-client functions out of the real src/common.rs, so the tests run the
// code the app runs rather than a copy that could drift.
use std::{env, fs, path::Path};

fn extract(src: &str, sig: &str) -> String {
    let start = src
        .find(sig)
        .unwrap_or_else(|| panic!("{sig} not found in src/common.rs"));
    let open = start + src[start..].find('{').expect("no body");
    let mut depth = 0;
    for (i, c) in src[open..].char_indices() {
        match c {
            '{' => depth += 1,
            '}' => {
                depth -= 1;
                if depth == 0 {
                    return src[start..open + i + 1].to_owned();
                }
            }
            _ => {}
        }
    }
    panic!("unbalanced braces in {sig}");
}

fn main() {
    let path = "../../src/common.rs";
    println!("cargo:rerun-if-changed={path}");
    let src = fs::read_to_string(path).expect("read src/common.rs");
    let mut out = String::new();
    for sig in [
        "fn read_custom_client_advanced_settings(",
        "pub fn apply_custom_client(",
    ] {
        out.push_str(&extract(&src, sig));
        out.push('\n');
    }
    let dst = Path::new(&env::var("OUT_DIR").unwrap()).join("custom_client.rs");
    fs::write(dst, out).unwrap();
}
