fn main() {
    let obj = format!("{}/panel.o", std::env::var("OUT_DIR").unwrap());
    assert!(std::process::Command::new("clang")
        .args(["-Os", "-fobjc-arc", "-c", "panel.m", "-o", &obj])
        .status()
        .unwrap()
        .success());
    println!("cargo:rerun-if-changed=panel.m");
    println!("cargo:rerun-if-changed=MenuExtras.h");
    println!("cargo:rerun-if-changed=Preview.h");
    println!("cargo:rustc-link-arg={obj}");
    let rt = std::process::Command::new("clang")
        .arg("--print-libgcc-file-name")
        .output()
        .unwrap();
    assert!(rt.status.success());
    println!(
        "cargo:rustc-link-arg={}",
        String::from_utf8(rt.stdout).unwrap().trim()
    );
    println!("cargo:rerun-if-env-changed=MACOSX_DEPLOYMENT_TARGET");
    println!("cargo:rustc-link-lib=framework=AppKit");
    for lib in [
        "AVFoundation",
        "CoreMedia",
        "ImageIO",
        "CoreGraphics",
        "QuartzCore",
    ] {
        println!("cargo:rustc-link-lib=framework={lib}");
    }
    println!("cargo:rustc-link-lib=framework=ApplicationServices");
    println!("cargo:rustc-link-lib=framework=Foundation");
    println!("cargo:rustc-link-lib=framework=ServiceManagement");
}
