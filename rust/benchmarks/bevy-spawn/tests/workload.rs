use std::process::Command;

fn burst(workers: usize) -> String {
    let output = Command::new(env!("CARGO_BIN_EXE_ironlion-bevy-spawn"))
        .args([workers.to_string(), "8192".into()])
        .output()
        .unwrap();
    assert!(
        output.status.success(),
        "{}",
        String::from_utf8_lossy(&output.stderr)
    );
    String::from_utf8(output.stdout).unwrap()
}

#[test]
fn single_worker_spawn_burst_assigns_unique_ids() {
    let report = burst(1);
    assert!(
        report.contains("pool_workers=1 observed_threads=1 "),
        "{report}"
    );
    assert!(
        report.contains("entities=8192 unique_ids=8192 "),
        "{report}"
    );
}

#[test]
fn multi_worker_spawn_burst_assigns_unique_ids() {
    let report = burst(4);
    assert!(report.contains("pool_workers=4 "), "{report}");
    assert!(
        report.contains("entities=8192 unique_ids=8192 "),
        "{report}"
    );
}
