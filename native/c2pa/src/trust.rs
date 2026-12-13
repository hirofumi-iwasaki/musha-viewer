use c2pa::validation_results::StatusCodes;
use serde_json::{json, Value};
use sha2::{Digest, Sha256};

pub const MANIFEST_URI: &str = "http://c2pa.org/conformance/trust-list";
pub const TSA_URI: &str = "http://c2pa.org/conformance/tsa-trust-list";
fn snapshot() -> Value {
    serde_json::from_str(include_str!("../trust/snapshot.json")).unwrap_or(Value::Null)
}
fn list_status(name: &str, uri: &str, now: Option<u64>) -> &'static str {
    let snapshot = snapshot();
    let list = &snapshot[name];
    let pem = match name {
        "manifest" => include_bytes!("../trust/C2PA-TRUST-LIST.pem").as_slice(),
        "tsa" => include_bytes!("../trust/C2PA-TSA-TRUST-LIST.pem").as_slice(),
        _ => return "invalid_list",
    };
    let digest = format!("{:x}", Sha256::digest(pem));
    if list["uri"].as_str() != Some(uri)
        || list["sequence"].as_u64().is_none()
        || list["pem_sha256"].as_str() != Some(digest.as_str())
    {
        return "invalid_list";
    }
    let parse = |field: &str| {
        list[field]
            .as_str()
            .and_then(|v| chrono::DateTime::parse_from_rfc3339(v).ok())
            .and_then(|v| u64::try_from(v.timestamp()).ok())
    };
    match (parse("issued_at"), parse("next_update"), now) {
        (Some(start), Some(end), _) if end <= start => "invalid_list",
        (Some(_), Some(_), None) => "clock_unavailable",
        (Some(start), Some(_), Some(now)) if now < start => "not_yet_valid",
        (Some(_), Some(end), Some(now)) if now >= end => "stale",
        (Some(_), Some(_), Some(_)) => "current",
        _ => "invalid_list",
    }
}
pub fn manifest_current(now: Option<u64>) -> bool {
    list_status("manifest", MANIFEST_URI, now) == "current"
}
pub fn tsa_current(now: Option<u64>) -> bool {
    list_status("tsa", TSA_URI, now) == "current"
}
pub fn metadata(now: Option<u64>) -> Value {
    let mut snapshot = snapshot();
    if let Some(m) = snapshot.get_mut("manifest") {
        m["status"] = json!(list_status("manifest", MANIFEST_URI, now));
    }
    if let Some(t) = snapshot.get_mut("tsa") {
        t["status"] = json!(list_status("tsa", TSA_URI, now));
    }
    snapshot
}

/// Offline evidence refers to credential validity at the SDK verification
/// time. It must not be presented as a fresh online status.
pub fn credential_warning(
    active: Option<&StatusCodes>,
    label: Option<&str>,
) -> Option<&'static str> {
    let target = format!("self#jumbf=/c2pa/{}/c2pa.signature", label?);
    let active = active?;
    let has = |code: &str| {
        active.failure.iter().chain(&active.informational).any(|s| {
            s.code() == code && s.ingredient_uri().is_none() && s.url() == Some(target.as_str())
        })
    };
    if has("signingCredential.ocsp.revoked") {
        Some("revoked")
    } else if has("signingCredential.expired") || has("claimSignature.outsideValidity") {
        Some("outside_validity")
    } else if has("signingCredential.invalid") {
        Some("invalid")
    } else {
        None
    }
}

pub fn evaluate(
    active: Option<&StatusCodes>,
    label: Option<&str>,
    now: Option<u64>,
) -> ((&'static str, &'static str), (&'static str, &'static str)) {
    let Some(active) = active else {
        return (
            ("unknown", "missing_evidence"),
            ("unknown", "missing_evidence"),
        );
    };
    let all = active
        .success
        .iter()
        .chain(&active.informational)
        .chain(&active.failure);
    let Some(label) = label else {
        return (
            ("unknown", "missing_evidence"),
            ("unknown", "missing_evidence"),
        );
    };
    let target = format!("self#jumbf=/c2pa/{label}/c2pa.signature");
    let target = target.as_str();
    let has = |code: &str| {
        all.clone()
            .any(|s| s.code() == code && s.ingredient_uri().is_none() && s.url() == Some(target))
    };
    let trusted = active
        .success
        .iter()
        .filter(|s| {
            s.code() == "signingCredential.trusted"
                && s.ingredient_uri().is_none()
                && s.url() == Some(target)
        })
        .collect::<Vec<_>>();
    let untrusted = has("signingCredential.untrusted");
    let signer = if !manifest_current(now) {
        ("unknown", list_status("manifest", MANIFEST_URI, now))
    } else if !trusted.is_empty() && untrusted {
        ("unknown", "contradictory_evidence")
    } else if trusted.len() == 1 && trusted[0].trust_list_uri() == Some(MANIFEST_URI) {
        ("trusted", "official_list")
    } else if !trusted.is_empty() {
        ("unknown", "missing_or_mismatched_uri")
    } else if untrusted && (has("signingCredential.expired") || has("signingCredential.invalid")) {
        ("unknown", "credential_invalid")
    } else if untrusted {
        ("untrusted", "no_chain")
    } else {
        ("unknown", "missing_evidence")
    };
    let ts_trusted = active
        .success
        .iter()
        .filter(|s| {
            s.code() == "timeStamp.trusted"
                && s.ingredient_uri().is_none()
                && s.url() == Some(target)
        })
        .collect::<Vec<_>>();
    let ts_valid = active
        .success
        .iter()
        .filter(|s| {
            s.code() == "timeStamp.validated"
                && s.ingredient_uri().is_none()
                && s.url() == Some(target)
        })
        .collect::<Vec<_>>();
    let ts_untrusted = has("timeStamp.untrusted");
    let any_ts = all.clone().any(|s| {
        s.code().starts_with("timeStamp.")
            && s.ingredient_uri().is_none()
            && s.url() == Some(target)
    });
    let timestamp = if !any_ts {
        ("absent", "no_timestamp")
    } else if !tsa_current(now) {
        ("unknown", list_status("tsa", TSA_URI, now))
    } else if !ts_trusted.is_empty() && ts_untrusted {
        ("unknown", "contradictory_evidence")
    } else if ts_trusted.len() == 1
        && ts_valid.len() == 1
        && ts_trusted[0].trust_list_uri() == Some(TSA_URI)
        && ts_trusted[0].url().is_some()
        && ts_trusted[0].url() == ts_valid[0].url()
    {
        ("trusted", "official_list")
    } else if !ts_trusted.is_empty() {
        ("unknown", "missing_or_mismatched_evidence")
    } else if ts_untrusted {
        ("untrusted", "no_chain")
    } else {
        ("unknown", "missing_evidence")
    };
    (signer, timestamp)
}

#[cfg(test)]
mod tests {
    use super::*;
    use c2pa::validation_status::ValidationStatus;
    fn status(code: &str, uri: Option<&str>, url: Option<&str>) -> ValidationStatus {
        let mut s: ValidationStatus = serde_json::from_value(json!({"code":code})).unwrap();
        if let Some(uri) = uri {
            s = s.set_trust_list_uri(uri);
        }
        if let Some(url) = url {
            s = s.set_url(url);
        }
        s
    }
    const MANIFEST_START: u64 = 1795651933;
    const MANIFEST_END: u64 = 1803427933;
    const TSA_END: u64 = 1803423068;
    #[test]
    fn list_validity_boundaries_are_independent() {
        assert_eq!(
            list_status("manifest", MANIFEST_URI, None),
            "clock_unavailable"
        );
        assert_eq!(
            list_status("manifest", MANIFEST_URI, Some(MANIFEST_START - 1)),
            "not_yet_valid"
        );
        assert!(manifest_current(Some(MANIFEST_START)));
        assert!(!manifest_current(Some(MANIFEST_END)));
        assert!(!tsa_current(Some(TSA_END)));
        assert!(manifest_current(Some(TSA_END)));
    }
    #[test]
    fn embedded_pem_matches_snapshot_and_corruption_changes_digest() {
        let snapshot = snapshot();
        for (name, bytes) in [
            (
                "manifest",
                include_bytes!("../trust/C2PA-TRUST-LIST.pem").as_slice(),
            ),
            (
                "tsa",
                include_bytes!("../trust/C2PA-TSA-TRUST-LIST.pem").as_slice(),
            ),
        ] {
            let expected = snapshot[name]["pem_sha256"].as_str().unwrap();
            assert_eq!(format!("{:x}", Sha256::digest(bytes)), expected);
            let mut damaged = bytes.to_vec();
            damaged[0] ^= 1;
            assert_ne!(format!("{:x}", Sha256::digest(&damaged)), expected);
        }
    }
    #[test]
    fn signer_requires_official_uri_and_no_conflict() {
        let now = Some(MANIFEST_START + 1);
        let mut codes = StatusCodes::default();
        codes.success.push(status(
            "claimSignature.validated",
            None,
            Some("self#jumbf=/c2pa/test/c2pa.signature"),
        ));
        codes.success.push(status(
            "signingCredential.trusted",
            Some(MANIFEST_URI),
            Some("self#jumbf=/c2pa/test/c2pa.signature"),
        ));
        assert_eq!(evaluate(Some(&codes), Some("test"), now).0 .0, "trusted");
        codes.failure.push(status(
            "signingCredential.untrusted",
            None,
            Some("self#jumbf=/c2pa/test/c2pa.signature"),
        ));
        assert_eq!(evaluate(Some(&codes), Some("test"), now).0 .0, "unknown");
        codes.failure.clear();
        codes.success[1] = status(
            "signingCredential.trusted",
            None,
            Some("self#jumbf=/c2pa/test/c2pa.signature"),
        );
        assert_eq!(evaluate(Some(&codes), Some("test"), now).0 .0, "unknown");
        codes.success.pop();
        codes.failure.push(status(
            "signingCredential.untrusted",
            None,
            Some("self#jumbf=/c2pa/test/c2pa.signature"),
        ));
        assert_eq!(evaluate(Some(&codes), Some("test"), now).0 .0, "untrusted");
        assert_eq!(
            evaluate(Some(&codes), Some("test"), Some(MANIFEST_END))
                .0
                 .0,
            "unknown"
        );
    }
    #[test]
    fn credential_warning_is_scoped_to_the_active_signature() {
        let mut codes = StatusCodes::default();
        let url = Some("self#jumbf=/c2pa/one/c2pa.signature");
        codes
            .failure
            .push(status("signingCredential.expired", None, url));
        assert_eq!(
            credential_warning(Some(&codes), Some("one")),
            Some("outside_validity")
        );
        codes
            .failure
            .push(status("signingCredential.ocsp.revoked", None, url));
        assert_eq!(
            credential_warning(Some(&codes), Some("one")),
            Some("revoked")
        );
        assert_eq!(credential_warning(Some(&codes), Some("two")), None);
    }

    #[test]
    fn timestamp_requires_matching_token_and_uri() {
        let now = Some(MANIFEST_START + 1);
        let mut codes = StatusCodes::default();
        codes.success.push(status(
            "claimSignature.validated",
            None,
            Some("self#jumbf=/c2pa/test/c2pa.signature"),
        ));
        assert_eq!(evaluate(Some(&codes), Some("test"), now).1 .0, "absent");
        codes.success.push(status(
            "timeStamp.validated",
            None,
            Some("self#jumbf=/c2pa/test/c2pa.signature"),
        ));
        codes.success.push(status(
            "timeStamp.trusted",
            Some(TSA_URI),
            Some("self#jumbf=/c2pa/test/c2pa.signature"),
        ));
        assert_eq!(evaluate(Some(&codes), Some("test"), now).1 .0, "trusted");
        codes.success[2] = status("timeStamp.trusted", Some(TSA_URI), Some("other"));
        assert_eq!(evaluate(Some(&codes), Some("test"), now).1 .0, "unknown");
        codes.success.pop();
        codes.informational.push(status(
            "timeStamp.untrusted",
            None,
            Some("self#jumbf=/c2pa/test/c2pa.signature"),
        ));
        assert_eq!(evaluate(Some(&codes), Some("test"), now).1 .0, "untrusted");
        assert_eq!(
            evaluate(Some(&codes), Some("test"), Some(TSA_END)).1 .0,
            "unknown"
        );
    }
}
