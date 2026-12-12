//! The host's signed password report must verify on the manager (Python `cryptography` Ed25519).
use hbb_common::rand::{distributions::Alphanumeric, rngs::OsRng, Rng};
use hbb_common::sodiumoxide::crypto::sign;
use nta_verify::nta::host_password_signed_msg;

#[test]
fn signed_message_matches_the_manager() {
    let msg = host_password_signed_msg("123456789", "Abc123XYZ", "1765500000");
    assert_eq!(msg, b"nta-host-password\x00123456789\x00Abc123XYZ\x001765500000".to_vec());
    let seed = sign::Seed::from_slice(&(0u8..32).collect::<Vec<_>>()).unwrap();
    let (_pk, sk) = sign::keypair_from_seed(&seed);
    let sig = sign::sign_detached(&msg, &sk);
    // Computed with Python cryptography's Ed25519 for the same seed and message.
    assert_eq!(
        base64_encode(&sig.to_bytes()),
        "FDq/NY3RCiL18Rr18ryp29eDlZCMIUQNUZiHQd7zIUUpl+w2XTN8jY+G+PxuHCfUFJMmZWcGbY+gtFgB4gtSAA=="
    );
    let pw: String = OsRng.sample_iter(&Alphanumeric).take(20).map(char::from).collect();
    assert_eq!(pw.len(), 20);
}

fn base64_encode(b: &[u8]) -> String {
    hbb_common::base64::encode(b)
}
