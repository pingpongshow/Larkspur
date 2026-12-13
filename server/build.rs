//! Finds the graphics library that also draws the apps.
fn main() {
    println!("cargo:rerun-if-env-changed=LARKSPUR_PREFIX");
    let prefix = std::env::var("LARKSPUR_PREFIX").unwrap_or_else(|_| "/opt/larkspur".into());
    println!("cargo:rustc-link-search=native={prefix}/lib");
    println!("cargo:rustc-link-lib=dylib=larkspur-graphics");
}
