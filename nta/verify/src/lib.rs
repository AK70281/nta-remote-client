//! See Cargo.toml. `common` holds the two functions copied from src/common.rs by build.rs.
pub mod common {
    use base::config::keys;
    use hbb_common::config;
    use std::collections::HashMap;
    include!(concat!(env!("OUT_DIR"), "/custom_client.rs"));
}

#[path = "../../../src/nta.rs"]
pub mod nta;
