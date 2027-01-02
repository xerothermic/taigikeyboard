//! What touches may mean, with how likely each reading is.

/// A word that touches may mean.
#[derive(Clone, Debug, PartialEq)]
pub struct Reading {
    /// What it writes.
    pub text: String,
    /// How likely it is what was meant, from 0 to 1.
    pub probability: f32,
}

/// The readings of `costs`, each text with its −ln p up to a constant, likeliest first. A text
/// that comes more than once counts at its lowest cost.
pub(crate) fn ranked(costs: impl IntoIterator<Item = (f32, String)>) -> Vec<Reading> {
    ranked_beside(costs, f32::INFINITY)
}

/// The same where something may be meant that is none of them and costs `other`.
pub(crate) fn ranked_beside(
    costs: impl IntoIterator<Item = (f32, String)>,
    other: f32,
) -> Vec<Reading> {
    let mut distinct: Vec<(f32, String)> = Vec::new();
    for (cost, text) in costs {
        match distinct.iter_mut().find(|(_, other)| *other == text) {
            Some((lower, _)) => *lower = lower.min(cost),
            None => distinct.push((cost, text)),
        }
    }
    distinct.sort_by(|a, b| a.0.total_cmp(&b.0));
    let Some(&(lowest, _)) = distinct.first() else {
        return Vec::new();
    };
    let share = |cost: f32| (lowest - cost).exp();
    let total: f32 = distinct.iter().map(|&(cost, _)| share(cost)).sum();
    let total = total + share(other);
    distinct
        .into_iter()
        .map(|(cost, text)| Reading {
            text,
            probability: share(cost) / total,
        })
        .collect()
}

/// What several things cost together when any one of them will do, each cost a −ln p; infinite for
/// none.
pub(crate) fn joined(costs: impl Iterator<Item = f32> + Clone) -> f32 {
    let least = costs.clone().fold(f32::INFINITY, f32::min);
    if least.is_infinite() {
        return least;
    }
    let shares: f32 = costs.map(|cost| (least - cost).exp()).sum();
    least - shares.ln()
}

#[cfg(test)]
mod tests {
    use super::*;

    fn costs(list: &[(f32, &str)]) -> Vec<(f32, String)> {
        let costs = list.iter();
        costs.map(|&(cost, text)| (cost, text.to_owned())).collect()
    }

    #[test]
    fn readings_share_the_whole_by_their_costs() {
        // e^0 : e^-ln 3 = 3 : 1.
        let third = 3f32.ln();
        let readings = ranked(costs(&[(third, "b"), (0.0, "a"), (9.0, "a")]));
        assert_eq!([&*readings[0].text, &readings[1].text], ["a", "b"]);
        assert!((readings[0].probability - 0.75).abs() < 1e-6);
        assert_eq!(readings.len(), 2);
        assert!(ranked(Vec::new()).is_empty());
    }

    #[test]
    fn what_is_none_of_them_takes_its_share() {
        let beside = |other| ranked_beside(costs(&[(1.0, "a")]), other)[0].probability;
        assert_eq!(beside(f32::INFINITY), 1.0);
        assert!((beside(1.0) - 0.5).abs() < 1e-6);
        // As one of them would that costs the same.
        let listed = ranked(costs(&[(1.0, "a"), (4.0, "b")]))[0].probability;
        assert!((beside(4.0) - listed).abs() < 1e-6);
    }

    #[test]
    fn several_things_cost_less_together_than_the_cheapest() {
        assert!((joined([2.0, 2.0].into_iter()) - (2.0 - 2f32.ln())).abs() < 1e-6);
        // Too dear to have a probability that an f32 holds.
        assert!((joined([500.0, 500.0].into_iter()) - (500.0 - 2f32.ln())).abs() < 1e-3);
        assert_eq!(joined([f32::INFINITY].into_iter()), f32::INFINITY);
        assert_eq!(joined([].into_iter()), f32::INFINITY);
    }
}
