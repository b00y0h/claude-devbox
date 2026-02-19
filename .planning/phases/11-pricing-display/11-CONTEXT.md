# Phase 11: Pricing Display - Context

**Gathered:** 2026-02-19
**Status:** Ready for planning

<domain>
## Phase Boundary

Display cost estimates and session summaries to users. Users see cost before launching instances, can check running cost during sessions, and receive detailed summaries after instance stops. No pricing API integration — use hardcoded rates.

</domain>

<decisions>
## Implementation Decisions

### Cost presentation
- Show both hourly and monthly: "$0.08/hr (~$60/month)"
- Smart rounding: round small amounts, keep precision for larger (e.g., $0.08/hr but $1.23/hr)
- USD symbol only, no explicit currency label
- Monthly estimate uses AWS standard 730 hours (hourly × 730)

### Display timing
- Show cost at instance selection (before confirmation step)
- Add shell alias/function 'cost' in SSM session for on-demand running cost check
- Show end-of-session summary when instance stops (not just on disconnect)

### Cost breakdown
- Single total only — no itemized breakdown
- No verbose/detailed view option
- Instance compute cost only — exclude EBS storage
- Ignore data transfer costs

### Session summary
- Detailed stats: instance name, type, region, start/end times, duration, cost
- Human readable duration format: "2h 15m" (not decimal)
- Persist to log file: ~/.devbox/session-history.log
- Full context in log: date, instance ID, type, region, name, start/end times, duration, cost

### Claude's Discretion
- Exact formatting and layout of cost display
- How to implement the 'cost' shell alias
- Log file format (JSON vs plain text)
- Cache implementation for hardcoded rates

</decisions>

<specifics>
## Specific Ideas

- Keep display simple — just the total, no component breakdown
- Session log should be useful for tracking spend over time

</specifics>

<deferred>
## Deferred Ideas

None — discussion stayed within phase scope

</deferred>

---

*Phase: 11-pricing-display*
*Context gathered: 2026-02-19*
