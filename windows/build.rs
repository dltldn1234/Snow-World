//! Puts the icon and the manifest into the program.

fn main() {
    println!("cargo:rerun-if-changed=assets");
    // The resource compiler only exists on Windows; checking the code elsewhere does without it.
    #[cfg(windows)]
    embed_resource::compile("assets/app.rc", embed_resource::NONE).manifest_required().unwrap();
}
