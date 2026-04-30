import Foundation
import HealthKit

enum HealthKitServiceError: LocalizedError {
    case unavailable
    case authorizationDenied

    var errorDescription: String? {
        switch self {
        case .unavailable: return "Apple Health is not available on this device."
        case .authorizationDenied: return "Apple Health access was not granted. Open Settings → Privacy → Health to allow access."
        }
    }
}

final class HealthKitService {
    private let store = HKHealthStore()
    private let calendar = Calendar.current
    private var sleepObserverQuery: HKObserverQuery?

    var isHealthDataAvailable: Bool { HKHealthStore.isHealthDataAvailable() }

    func requestAuthorization() async throws {
        guard isHealthDataAvailable else { throw HealthKitServiceError.unavailable }
        let writeQIds: [HKQuantityTypeIdentifier] = [
            .dietaryEnergyConsumed, .dietaryWater, .dietaryProtein, .dietaryCarbohydrates,
            .dietaryFatTotal, .dietaryFiber, .bodyMass, .bodyFatPercentage, .bloodGlucose,
            .bloodPressureSystolic, .bloodPressureDiastolic,
        ]
        let shareTypes = Set<HKSampleType>(writeQIds.compactMap { HKObjectType.quantityType(forIdentifier: $0) })
        try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, Error>) in
            store.requestAuthorization(toShare: shareTypes, read: readTypes) { ok, err in
                if let err { c.resume(throwing: err); return }
                guard ok else { c.resume(throwing: HealthKitServiceError.authorizationDenied); return }
                c.resume()
            }
        }
    }

    private func hkFirstNumber(from str: String) -> Double? {
        var numStr = ""; var found = false; var dot = false
        for c in str {
            if c.isNumber { numStr.append(c); found = true }
            else if c == "." && found && !dot { numStr.append(c); dot = true }
            else if found { break }
        }
        return found ? Double(numStr) : nil
    }

    func fetchDashboardSections() async throws -> [HealthSection] {
        async let activity    = fetchActivitySection()
        async let mobility    = fetchMobilitySection()
        async let heart       = fetchHeartSection()
        async let body        = fetchBodySection()
        async let sleep       = fetchSleepSection()
        async let nutrition   = fetchNutritionSection()
        async let mindfulness = fetchMindfulnessSection()
        return try await [activity, heart, body, sleep, nutrition, mindfulness, mobility]
    }

    // MARK: - Activity

    private func fetchActivitySection() async throws -> HealthSection {
        async let steps     = sumToday(.stepCount,               unit: .count())
        async let walkDist  = sumToday(.distanceWalkingRunning,  unit: .meterUnit(with: .kilo))
        async let activeE   = sumToday(.activeEnergyBurned,      unit: .kilocalorie())
        async let basalE    = sumToday(.basalEnergyBurned,       unit: .kilocalorie())
        async let exercise  = sumToday(.appleExerciseTime,       unit: .minute())
        async let standT    = sumToday(.appleStandTime,          unit: .minute())
        async let flights   = sumToday(.flightsClimbed,          unit: .count())
        async let cycleDist = sumToday(.distanceCycling,         unit: .meterUnit(with: .kilo))
        async let swimDist  = sumToday(.distanceSwimming,        unit: .meter())
        async let swimStr   = sumToday(.swimmingStrokeCount,     unit: .count())
        async let physEff   = latestQ(.physicalEffort,           unit: metUnit)
        // Hourly intraday data for sparklines
        async let stepsHourly   = hourlyTodaySums(.stepCount,          unit: .count())
        async let activeEHourly = hourlyTodaySums(.activeEnergyBurned, unit: .kilocalorie())
        async let exerciseHourly = hourlyTodaySums(.appleExerciseTime, unit: .minute())

        let (s, wd, ae, be, ex, st, fl, cd, sd, ss, pe, sH, aeH, exH) =
            try await (steps, walkDist, activeE, basalE, exercise, standT, flights, cycleDist, swimDist, swimStr, physEff, stepsHourly, activeEHourly, exerciseHourly)

        var metrics: [HealthMetric] = [
            metric("steps",        "Steps",             fmtInt(s),                       "Today",  "figure.walk",        intradayPoints: sH),
            metric("walk-dist",    "Walk Distance",     "\(fmt(wd, d: 2)) km",           "Today",  "figure.walk.motion"),
            metric("active-e",     "Active Energy",     "\(fmtInt(ae)) kcal",            "Today",  "flame.fill",         intradayPoints: aeH),
            metric("basal-e",      "Resting Energy",    "\(fmtInt(be)) kcal",            "Today",  "bolt.heart.fill"),
            metric("exercise",     "Exercise",          "\(fmtInt(ex)) min",             "Today",  "figure.run",         intradayPoints: exH),
            metric("stand",        "Stand Time",        "\(fmtInt(st)) min",             "Today",  "figure.stand"),
            metric("flights",      "Flights Climbed",   fmtInt(fl),                      "Today",  "stairs"),
            metric("cycle-dist",   "Cycling",           "\(fmt(cd, d: 2)) km",           "Today",  "bicycle"),
        ]
        if sd > 0 { metrics.append(metric("swim-dist",    "Swim Distance",   "\(fmtInt(sd)) m",      "Today", "figure.pool.swim")) }
        if ss > 0 { metrics.append(metric("swim-strokes", "Swim Strokes",    fmtInt(ss),             "Today", "figure.pool.swim")) }
        if let pe { metrics.append(metric("physical-effort", "Physical Effort", "\(fmt(pe.value, d: 1)) METs", "Latest", "bolt.fill", lastUpdated: pe.date)) }

        // Time in daylight (iOS 17.2+)
        if #available(iOS 17.2, *) {
            if let dlMin = try? await sumToday(.timeInDaylight, unit: .minute()), dlMin > 0 {
                metrics.append(metric("daylight", "Time in Daylight", "\(fmtInt(dlMin)) min", "Today", "sun.max.fill"))
            }
        }

        return HealthSection(id: "activity", title: "Activity", systemImage: "figure.walk", metrics: metrics)
    }

    // MARK: - Mobility & Gait

    private func fetchMobilitySection() async throws -> HealthSection {
        async let walkSpeed   = latestQ(.walkingSpeed,                     unit: HKUnit.meter().unitDivided(by: .second()))
        async let stepLen     = latestQ(.walkingStepLength,                unit: .meterUnit(with: .centi))
        async let walkAsym    = latestQ(.walkingAsymmetryPercentage,       unit: .percent())
        async let doubleSup   = latestQ(.walkingDoubleSupportPercentage,   unit: .percent())
        async let stairUp     = latestQ(.stairAscentSpeed,                 unit: HKUnit.meter().unitDivided(by: .second()))
        async let stairDn     = latestQ(.stairDescentSpeed,               unit: HKUnit.meter().unitDivided(by: .second()))
        async let steady      = latestQ(.appleWalkingSteadiness,           unit: .percent())
        async let sixMinWalk  = latestQ(.sixMinuteWalkTestDistance,        unit: .meter())
        async let runSpd      = latestQ(.runningSpeed,                     unit: HKUnit.meter().unitDivided(by: .second()))
        async let runPwr      = latestQ(.runningPower,                     unit: HKUnit(from: "W"))
        async let runStride   = latestQ(.runningStrideLength,              unit: .meter())
        async let vertOsc     = latestQ(.runningVerticalOscillation,       unit: .meterUnit(with: .centi))
        async let gct         = latestQ(.runningGroundContactTime,         unit: .secondUnit(with: .milli))

        let (ws, sl, wa, ds, su, sd, st, smw, rs, rp, rstr, vo, g) =
            try await (walkSpeed, stepLen, walkAsym, doubleSup, stairUp, stairDn, steady, sixMinWalk, runSpd, runPwr, runStride, vertOsc, gct)

        var metrics: [HealthMetric] = []
        if let ws { metrics.append(metric("walk-speed",  "Walking Speed",        "\(fmt(ws.value * 3.6, d: 2)) km/h", "Latest", "figure.walk",        lastUpdated: ws.date)) }
        if let sl { metrics.append(metric("step-len",    "Step Length",          "\(fmt(sl.value, d: 1)) cm",          "Latest", "ruler.fill",         lastUpdated: sl.date)) }
        if let wa { metrics.append(metric("walk-asym",   "Walk Asymmetry",       "\(fmt(wa.value * 100, d: 1))%",      "Latest", "waveform.path",      lastUpdated: wa.date)) }
        if let ds { metrics.append(metric("double-sup",  "Double Support",       "\(fmt(ds.value * 100, d: 1))%",      "Latest", "figure.walk.motion", lastUpdated: ds.date)) }
        if let su { metrics.append(metric("stair-up",    "Stair Ascent",         "\(fmt(su.value, d: 2)) m/s",         "Latest", "arrow.up.stairs",    lastUpdated: su.date)) }
        if let sd { metrics.append(metric("stair-dn",    "Stair Descent",        "\(fmt(sd.value, d: 2)) m/s",         "Latest", "arrow.down.stairs",  lastUpdated: sd.date)) }
        if let st { metrics.append(metric("walk-steady", "Walk Steadiness",      "\(fmt(st.value * 100, d: 0))%",      "Latest", "figure.stand",       lastUpdated: st.date)) }
        if let smw { metrics.append(metric("6mwt",       "6-Min Walk Test",      "\(fmtInt(smw.value)) m",             "Latest", "figure.walk.arrival",lastUpdated: smw.date)) }
        if let rs { metrics.append(metric("run-speed",   "Running Speed",        "\(fmt(rs.value * 3.6, d: 2)) km/h",  "Latest", "figure.run",         lastUpdated: rs.date)) }
        if let rp { metrics.append(metric("run-power",   "Running Power",        "\(fmtInt(rp.value)) W",              "Latest", "bolt.fill",          lastUpdated: rp.date)) }
        if let rstr { metrics.append(metric("run-stride","Running Stride",       "\(fmt(rstr.value, d: 2)) m",         "Latest", "figure.run",         lastUpdated: rstr.date)) }
        if let vo { metrics.append(metric("vert-osc",    "Vertical Oscillation", "\(fmt(vo.value, d: 1)) cm",          "Latest", "arrow.up.arrow.down",lastUpdated: vo.date)) }
        if let g  { metrics.append(metric("gct",         "Ground Contact",       "\(fmtInt(g.value)) ms",              "Latest", "waveform",           lastUpdated: g.date)) }

        return HealthSection(id: "mobility", title: "Mobility & Running", systemImage: "figure.run", metrics: metrics)
    }

    // MARK: - Heart & Vitals

    private func fetchHeartSection() async throws -> HealthSection {
        let bpm     = HKUnit.count().unitDivided(by: .minute())
        let mmHg    = HKUnit.millimeterOfMercury()
        let vo2Unit = HKUnit.literUnit(with: .milli)
            .unitDivided(by: HKUnit.gramUnit(with: .kilo).unitMultiplied(by: .minute()))

        async let hr      = latestQ(.heartRate,                    unit: bpm)
        async let rhr     = latestQ(.restingHeartRate,             unit: bpm)
        async let whr     = latestQ(.walkingHeartRateAverage,      unit: bpm)
        async let hrv     = latestQ(.heartRateVariabilitySDNN,     unit: .secondUnit(with: .milli))
        async let vo2     = latestQ(.vo2Max,                       unit: vo2Unit)
        async let cardRec = latestQ(.heartRateRecoveryOneMinute,   unit: bpm)
        async let spo2    = latestQ(.oxygenSaturation,             unit: .percent())
        async let resp    = latestQ(.respiratoryRate,              unit: bpm)
        async let sysBP   = latestQ(.bloodPressureSystolic,        unit: mmHg)
        async let diaBP   = latestQ(.bloodPressureDiastolic,       unit: mmHg)
        async let temp    = latestQ(.bodyTemperature,              unit: .degreeCelsius())
        async let wristT   = latestQ(.appleSleepingWristTemperature, unit: .degreeCelsius())
        async let wristAvg = sevenDayAvg(.appleSleepingWristTemperature, unit: .degreeCelsius())
        // Hourly heart rate for sparkline
        async let hrHourly = hourlyTodayAvg(.heartRate, unit: bpm)

        let (h, r, w, hv, v, cr, o, rs, sys, dia, t, wt, wa, hrH) =
            try await (hr, rhr, whr, hrv, vo2, cardRec, spo2, resp, sysBP, diaBP, temp, wristT, wristAvg, hrHourly)

        var metrics: [HealthMetric] = [
            metric("hr",       "Heart Rate",       fmtOpt(h?.value,   suffix: " bpm",       d: 0), "Latest", "heart.fill",                    lastUpdated: h?.date, intradayPoints: hrH),
            metric("rhr",      "Resting HR",       fmtOpt(r?.value,   suffix: " bpm",       d: 0), "Latest", "waveform.path.ecg",             lastUpdated: r?.date),
            metric("whr",      "Walking Avg HR",   fmtOpt(w?.value,   suffix: " bpm",       d: 0), "Latest", "figure.walk.motion",            lastUpdated: w?.date),
            metric("hrv",      "HRV",              fmtOpt(hv?.value,  suffix: " ms",        d: 0), "Latest", "waveform.path.ecg.rectangle",   lastUpdated: hv?.date),
            metric("vo2",      "Cardio Fitness",   fmtOpt(v?.value,   suffix: " mL/kg·min", d: 1), "VO₂ Max", "lungs.fill",                   lastUpdated: v?.date),
            metric("spo2",     "Blood Oxygen",     fmtPct(o?.value),                                "Latest", "drop.fill",                     lastUpdated: o?.date),
            metric("resp",     "Respiratory Rate", fmtOpt(rs?.value,  suffix: " /min",      d: 0), "Latest", "lungs",                         lastUpdated: rs?.date),
            metric("sys-bp",   "Systolic BP",      fmtOpt(sys?.value, suffix: " mmHg",      d: 0), "Latest", "arrow.up.heart.fill",           lastUpdated: sys?.date),
            metric("dia-bp",   "Diastolic BP",     fmtOpt(dia?.value, suffix: " mmHg",      d: 0), "Latest", "arrow.down.heart.fill",         lastUpdated: dia?.date),
            metric("temp",     "Body Temp",        fmtOpt(t?.value,   suffix: " °C",        d: 1), "Latest", "thermometer.medium",            lastUpdated: t?.date),
        ]
        if let cr { metrics.append(metric("cardio-rec",  "Cardio Recovery", "\(fmtInt(cr.value)) bpm", "Latest", "heart.circle.fill", lastUpdated: cr.date)) }
        // Wrist temp: HealthKit stores the absolute °C reading; compute deviation from 7-day baseline.
        // Guard: abs(delta) <= 3 keeps only physiologically plausible deviations.
        if let wt {
            let wtVal = wt.value
            let delta: Double?
            if abs(wtVal) <= 3.0 {
                delta = wtVal       // rare case: already stored as a signed deviation
            } else if let wa, wa > 30 {
                delta = wtVal - wa  // normal case: absolute temp → subtract 7-day average
            } else {
                delta = nil
            }
            if let d = delta, abs(d) <= 3.0 {
                let sign = d >= 0 ? "+" : ""
                metrics.append(metric("wrist-temp", "Wrist Temp (Δ)", "\(sign)\(fmt(d, d: 2)) °C", "deviation from baseline", "thermometer.sun.fill"))
            }
        }

        return HealthSection(id: "heart", title: "Heart & Vitals", systemImage: "heart.fill", metrics: metrics)
    }

    // MARK: - Body Measurements

    private func fetchBodySection() async throws -> HealthSection {
        async let mass   = latestQ(.bodyMass,          unit: .gramUnit(with: .kilo))
        async let height = latestQ(.height,            unit: .meterUnit(with: .centi))
        async let bmi    = latestQ(.bodyMassIndex,     unit: .count())
        async let fat    = latestQ(.bodyFatPercentage, unit: .percent())
        async let lean   = latestQ(.leanBodyMass,      unit: .gramUnit(with: .kilo))

        let (m, h, b, f, l) = try await (mass, height, bmi, fat, lean)

        return HealthSection(id: "body", title: "Body Measurements", systemImage: "figure.arms.open", metrics: [
            metric("weight", "Weight",    fmtOpt(m?.value, suffix: " kg", d: 1), "Latest", "scalemass.fill", lastUpdated: m?.date),
            metric("height", "Height",   fmtOpt(h?.value, suffix: " cm", d: 0), "Latest", "ruler.fill",     lastUpdated: h?.date),
            metric("bmi",    "BMI",      fmtOpt(b?.value, suffix: "",    d: 1), "Latest", "chart.bar.fill",  lastUpdated: b?.date),
            metric("fat",    "Body Fat", fmtPct(f?.value),                       "Latest", "percent",         lastUpdated: f?.date),
            metric("lean",   "Lean Mass", fmtOpt(l?.value, suffix: " kg", d: 1),"Latest", "dumbbell.fill",   lastUpdated: l?.date),
        ])
    }

    // MARK: - Sleep

    private func fetchSleepSection() async throws -> HealthSection {
        let dur = await fetchSleepDurations()
        return HealthSection(id: "sleep", title: "Sleep", systemImage: "bed.double.fill", metrics: [
            metric("sleep-total", "Total Sleep",  fmtDur(dur.total), "Last night", "bed.double.fill"),
            metric("sleep-rem",   "REM Sleep",    fmtDur(dur.rem),   "Last night", "brain.head.profile"),
            metric("sleep-core",  "Core Sleep",   fmtDur(dur.core),  "Last night", "zzz"),
            metric("sleep-deep",  "Deep Sleep",   fmtDur(dur.deep),  "Last night", "moon.zzz.fill")
        ])
    }

    private struct SleepDurations {
        var total: TimeInterval? = nil
        var inBed: TimeInterval? = nil
        var rem: TimeInterval?   = nil
        var core: TimeInterval?  = nil
        var deep: TimeInterval?  = nil
    }

    private func fetchSleepDurations() async -> SleepDurations {
        guard let sleepType = HKObjectType.categoryType(forIdentifier: .sleepAnalysis) else { return SleepDurations() }
        // Query noon yesterday → noon today. todayNoon anchors to the calendar date (midnight + 12h),
        // so it's always correct whether you open the app at 7 AM or 7 PM.
        // If opened at 7 AM, todayNoon is a future time — HealthKit just returns no future samples.
        // options:[] (not .strictStartDate) includes samples whose start falls just before the window.
        let todayStart    = calendar.startOfDay(for: Date())
        let todayNoon     = calendar.date(byAdding: .hour, value: 12, to: todayStart) ?? Date()
        let yesterdayNoon = calendar.date(byAdding: .day,  value: -1, to: todayNoon)  ?? todayNoon.addingTimeInterval(-86_400)
        let pred  = HKQuery.predicateForSamples(withStart: yesterdayNoon, end: todayNoon, options: [])

        let allSamples: [HKCategorySample] = await withCheckedContinuation { cont in
            let q = HKSampleQuery(sampleType: sleepType, predicate: pred, limit: HKObjectQueryNoLimit, sortDescriptors: nil) { _, s, _ in
                cont.resume(returning: (s as? [HKCategorySample]) ?? [])
            }
            store.execute(q)
        }

        let appleSamples = allSamples.filter { $0.sourceRevision.source.bundleIdentifier.hasPrefix("com.apple") }
        let thirdPartySamples = allSamples.filter { !$0.sourceRevision.source.bundleIdentifier.hasPrefix("com.apple") }
        
        // 1. Build the true "Apple Coverage" map
        // We only consider periods where Apple actively recorded a concrete stage or was awake.
        // InBed is too broad (iPhone Bedtime) and shouldn't clip detailed 3rd party tracker data.
        var appleCoverageIntervals: [(Date, Date)] = []
        for s in appleSamples {
            if s.value == HKCategoryValueSleepAnalysis.awake.rawValue ||
               s.value == HKCategoryValueSleepAnalysis.asleepUnspecified.rawValue {
                appleCoverageIntervals.append((s.startDate, s.endDate))
            } else if #available(iOS 16, *) {
                if s.value == HKCategoryValueSleepAnalysis.asleepREM.rawValue ||
                   s.value == HKCategoryValueSleepAnalysis.asleepCore.rawValue ||
                   s.value == HKCategoryValueSleepAnalysis.asleepDeep.rawValue {
                    appleCoverageIntervals.append((s.startDate, s.endDate))
                }
            }
        }
        let appleCoverage = mergeIntervals(appleCoverageIntervals)
        
        // 2. Separate all samples into their proper buckets
        var remIntervals:    [(Date, Date)] = []
        var coreIntervals:   [(Date, Date)] = []
        var deepIntervals:   [(Date, Date)] = []
        var unspecIntervals: [(Date, Date)] = []
        var bedIntervals:    [(Date, Date)] = []
        var awakeIntervals:  [(Date, Date)] = []

        func addSample(_ value: Int, _ intervals: [(Date, Date)]) {
            if value == HKCategoryValueSleepAnalysis.inBed.rawValue { bedIntervals.append(contentsOf: intervals) }
            else if value == HKCategoryValueSleepAnalysis.awake.rawValue { awakeIntervals.append(contentsOf: intervals) }
            else if value == HKCategoryValueSleepAnalysis.asleepUnspecified.rawValue { unspecIntervals.append(contentsOf: intervals) }
            else if #available(iOS 16, *) {
                if value == HKCategoryValueSleepAnalysis.asleepREM.rawValue { remIntervals.append(contentsOf: intervals) }
                else if value == HKCategoryValueSleepAnalysis.asleepCore.rawValue { coreIntervals.append(contentsOf: intervals) }
                else if value == HKCategoryValueSleepAnalysis.asleepDeep.rawValue { deepIntervals.append(contentsOf: intervals) }
            }
        }
        
        // 3. Add Apple samples natively (absolute priority)
        for s in appleSamples { addSample(s.value, [(s.startDate, s.endDate)]) }
        
        // 4. Clip Third-Party samples against Apple Coverage and add surviving fragments natively
        for s in thirdPartySamples {
            // Do not clip third-party 'inBed' against the coverage mask.
            if s.value == HKCategoryValueSleepAnalysis.inBed.rawValue {
                addSample(s.value, [(s.startDate, s.endDate)])
                continue
            }
            let survivingFragments = subtractIntervals(appleCoverage, from: (s.startDate, s.endDate))
            addSample(s.value, survivingFragments)
        }

        // Merge overlapping intervals per stage to eliminate double-counting
        let remTotal  = mergeAndSum(remIntervals)
        let coreTotal = mergeAndSum(coreIntervals)
        let deepTotal = mergeAndSum(deepIntervals)

        // Total asleep = merge of all staged intervals; fall back to unspecified if no staged data
        let allStaged    = remIntervals + coreIntervals + deepIntervals
        let mergedStaged = mergeAndSum(allStaged)
        let totalSleep   = mergedStaged > 0 ? mergedStaged : mergeAndSum(unspecIntervals)

        // Time in Bed: use explicit inBed samples if present; otherwise asleep + awake intervals
        // (Apple Watch writes staged + awake but not inBed; inBed is from iPhone Bedtime only)
        let mergedBed = mergeAndSum(bedIntervals)
        let sessionBed = mergeAndSum(allStaged + unspecIntervals + awakeIntervals)
        let totalBed  = mergedBed > 0 ? mergedBed : sessionBed

        return SleepDurations(
            total: totalSleep > 0 ? totalSleep : nil,
            inBed: totalBed   > 0 ? totalBed   : nil,
            rem:   remTotal   > 0 ? remTotal    : nil,
            core:  coreTotal  > 0 ? coreTotal   : nil,
            deep:  deepTotal  > 0 ? deepTotal   : nil
        )
    }

    /// Merges overlapping time intervals into a clean non-overlapping array
    private func mergeIntervals(_ intervals: [(Date, Date)]) -> [(Date, Date)] {
        guard !intervals.isEmpty else { return [] }
        let sorted = intervals.sorted { $0.0 < $1.0 }
        var merged: [(Date, Date)] = []
        var current = sorted[0]
        
        for next in sorted.dropFirst() {
            if next.0 <= current.1 {
                if next.1 > current.1 { current.1 = next.1 }
            } else {
                merged.append(current)
                current = next
            }
        }
        merged.append(current)
        return merged
    }

    /// Subtracts a list of covered intervals from a target interval, returning the surviving leftover fragments.
    private func subtractIntervals(_ coverage: [(Date, Date)], from target: (Date, Date)) -> [(Date, Date)] {
        var results = [target]
        for cov in coverage {
            var nextResults: [(Date, Date)] = []
            for r in results {
                if cov.1 <= r.0 || cov.0 >= r.1 {
                    nextResults.append(r) // No overlap
                } else {
                    if cov.0 > r.0 && cov.1 < r.1 {
                        nextResults.append((r.0, cov.0))
                        nextResults.append((cov.1, r.1))
                    } else if cov.0 <= r.0 && cov.1 >= r.1 {
                        // Completely covered, destroy r
                    } else if cov.0 <= r.0 {
                        nextResults.append((cov.1, r.1))
                    } else {
                        nextResults.append((r.0, cov.0))
                    }
                }
            }
            results = nextResults
        }
        return results
    }

    /// Merges overlapping time intervals and returns the total unique duration.
    private func mergeAndSum(_ intervals: [(Date, Date)]) -> TimeInterval {
        let merged = mergeIntervals(intervals)
        return merged.reduce(0) { $0 + $1.1.timeIntervalSince($1.0) }
    }

    // MARK: - Nutrition (Comprehensive)

    private func fetchNutritionSection() async throws -> HealthSection {
        async let energy   = sumToday(.dietaryEnergyConsumed, unit: .kilocalorie())
        async let water    = sumToday(.dietaryWater,          unit: .literUnit(with: .milli))
        async let protein  = sumToday(.dietaryProtein,        unit: .gram())
        async let carbs    = sumToday(.dietaryCarbohydrates,  unit: .gram())
        async let fat      = sumToday(.dietaryFatTotal,       unit: .gram())
        async let fiber    = sumToday(.dietaryFiber,          unit: .gram())
        async let sugar    = sumToday(.dietarySugar,          unit: .gram())
        async let satFat   = sumToday(.dietaryFatSaturated,   unit: .gram())
        async let sodium   = sumToday(.dietarySodium,         unit: .gram())
        async let cholest  = sumToday(.dietaryCholesterol,    unit: .gram())

        let (e, w, p, c, f, fi, su, sf, so, ch) = try await (energy, water, protein, carbs, fat, fiber, sugar, satFat, sodium, cholest)

        // Sodium from grams → mg, Cholesterol from grams → mg
        let sodiumMg = so * 1000
        let cholMg   = ch * 1000

        var metrics: [HealthMetric] = [
            metric("diet-e",    "Dietary Energy",  e  > 0 ? "\(fmtInt(e)) kcal"  : "No data", "Today", "flame"),
            metric("water",     "Water",           w  > 0 ? "\(fmtInt(w)) mL"    : "No data", "Today", "drop.fill"),
            metric("protein",   "Protein",         p  > 0 ? "\(fmt(p,  d:1)) g"  : "No data", "Today", "p.circle.fill"),
            metric("carbs",     "Carbohydrates",   c  > 0 ? "\(fmt(c,  d:1)) g"  : "No data", "Today", "c.circle.fill"),
            metric("nfat",      "Total Fat",       f  > 0 ? "\(fmt(f,  d:1)) g"  : "No data", "Today", "drop.triangle.fill"),
            metric("fiber",     "Fiber",           fi > 0 ? "\(fmt(fi, d:1)) g"  : "No data", "Today", "leaf.fill"),
            metric("diet-sugar","Sugar",           su > 0 ? "\(fmt(su, d:1)) g"  : "No data", "Today", "cube.fill"),
            metric("sat-fat",   "Saturated Fat",   sf > 0 ? "\(fmt(sf, d:1)) g"  : "No data", "Today", "heart.slash.fill"),
            metric("sodium",    "Sodium",          sodiumMg > 0 ? "\(fmtInt(sodiumMg)) mg" : "No data", "Today", "drop.halffull"),
            metric("cholesterol","Cholesterol",    cholMg   > 0 ? "\(fmtInt(cholMg)) mg"   : "No data", "Today", "allergens.fill"),
        ]
        return HealthSection(id: "nutrition", title: "Nutrition", systemImage: "fork.knife", metrics: metrics)
    }

    // MARK: - Mindfulness

    private func fetchMindfulnessSection() async throws -> HealthSection {
        let minutes = await fetchMindfulSeconds()
        let display = minutes != nil ? "\(Int((minutes! / 60).rounded())) min" : "No data"
        return HealthSection(id: "mindfulness", title: "Mindfulness", systemImage: "brain.head.profile", metrics: [
            metric("mindful", "Mindful Minutes", display, "Today", "brain.head.profile"),
        ])
    }

    private func fetchMindfulSeconds() async -> TimeInterval? {
        guard let type = HKObjectType.categoryType(forIdentifier: .mindfulSession) else { return nil }
        let start = calendar.startOfDay(for: Date())
        let pred  = HKQuery.predicateForSamples(withStart: start, end: Date(), options: .strictStartDate)
        return await withCheckedContinuation { cont in
            let q = HKSampleQuery(sampleType: type, predicate: pred, limit: HKObjectQueryNoLimit, sortDescriptors: nil) { _, s, _ in
                let total = (s ?? []).reduce(0.0) { $0 + $1.endDate.timeIntervalSince($1.startDate) }
                cont.resume(returning: total > 0 ? total : nil)
            }
            store.execute(q)
        }
    }

    // MARK: - Write

    func writeHealthData(from analysis: HealthImageAnalysis) async throws -> [String] {
        guard isHealthDataAvailable else { throw HealthKitServiceError.unavailable }

        let writeQIds: [HKQuantityTypeIdentifier] = [
            .dietaryEnergyConsumed, .dietaryProtein, .dietaryCarbohydrates,
            .dietaryFatTotal, .dietaryFiber, .dietarySugar,
            .dietaryFatSaturated, .dietarySodium, .dietaryCholesterol, .dietaryWater,
            .bodyMass, .bodyFatPercentage, .bloodGlucose,
            .bloodPressureSystolic, .bloodPressureDiastolic
        ]
        var shareTypes = Set<HKSampleType>(writeQIds.compactMap { HKObjectType.quantityType(forIdentifier: $0) })
        if let bpType = HKObjectType.correlationType(forIdentifier: .bloodPressure) { shareTypes.insert(bpType) }

        try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, Error>) in
            store.requestAuthorization(toShare: shareTypes, read: nil) { _, err in
                if let err { c.resume(throwing: err) } else { c.resume() }
            }
        }

        var saved: [String] = []
        var samples: [HKObject] = []
        let now = Date()

        func qty(_ id: HKQuantityTypeIdentifier, unit: HKUnit, value: Double, label: String) {
            guard let type = HKObjectType.quantityType(forIdentifier: id) else { return }
            samples.append(HKQuantitySample(type: type, quantity: HKQuantity(unit: unit, doubleValue: value), start: now, end: now))
            saved.append(label)
        }

        if let v = analysis.dietaryEnergy        { qty(.dietaryEnergyConsumed,   unit: .kilocalorie(),           value: v,       label: "Calories: \(Int(v)) kcal") }
        if let v = analysis.dietaryProtein       { qty(.dietaryProtein,          unit: .gram(),                  value: v,       label: "Protein: \(v)g") }
        if let v = analysis.dietaryCarbohydrates { qty(.dietaryCarbohydrates,    unit: .gram(),                  value: v,       label: "Carbohydrates: \(v)g") }
        if let v = analysis.dietaryFatTotal      { qty(.dietaryFatTotal,         unit: .gram(),                  value: v,       label: "Fat: \(v)g") }
        if let v = analysis.dietaryFiber         { qty(.dietaryFiber,            unit: .gram(),                  value: v,       label: "Fiber: \(v)g") }
        if let v = analysis.dietarySugar         { qty(.dietarySugar,            unit: .gram(),                  value: v,       label: "Sugar: \(v)g") }
        if let v = analysis.dietaryFatSaturated  { qty(.dietaryFatSaturated,     unit: .gram(),                  value: v,       label: "Saturated Fat: \(v)g") }
        if let v = analysis.dietarySodium        { qty(.dietarySodium,           unit: .gramUnit(with: .milli),  value: v,       label: "Sodium: \(Int(v)) mg") }
        if let v = analysis.dietaryCholesterol   { qty(.dietaryCholesterol,      unit: .gramUnit(with: .milli),  value: v,       label: "Cholesterol: \(Int(v)) mg") }
        if let v = analysis.dietaryWater         { qty(.dietaryWater,            unit: .literUnit(with: .milli), value: v,       label: "Water: \(Int(v))mL") }
        if let v = analysis.bodyMass             { qty(.bodyMass,                unit: .gramUnit(with: .kilo),   value: v,       label: "Weight: \(v)kg") }
        if let v = analysis.bodyFatPercentage    { qty(.bodyFatPercentage,       unit: .percent(),               value: v/100.0, label: "Body Fat: \(v)%") }
        if let v = analysis.bloodGlucose         { qty(.bloodGlucose,            unit: HKUnit(from: "mg/dL"),    value: v,       label: "Blood Glucose: \(Int(v)) mg/dL") }

        if let sys = analysis.bloodPressureSystolic, let dia = analysis.bloodPressureDiastolic,
           let sysType = HKObjectType.quantityType(forIdentifier: .bloodPressureSystolic),
           let diaType = HKObjectType.quantityType(forIdentifier: .bloodPressureDiastolic),
           let bpType  = HKObjectType.correlationType(forIdentifier: .bloodPressure) {
            let mmHg = HKUnit.millimeterOfMercury()
            let sysSample = HKQuantitySample(type: sysType, quantity: HKQuantity(unit: mmHg, doubleValue: sys), start: now, end: now)
            let diaSample = HKQuantitySample(type: diaType, quantity: HKQuantity(unit: mmHg, doubleValue: dia), start: now, end: now)
            samples.append(HKCorrelation(type: bpType, start: now, end: now, objects: [sysSample, diaSample]))
            saved.append("Blood Pressure: \(Int(sys))/\(Int(dia)) mmHg")
        }

        guard !samples.isEmpty else { return [] }

        try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, Error>) in
            store.save(samples) { _, err in
                if let err { c.resume(throwing: err) } else { c.resume() }
            }
        }
        return saved
    }

    // MARK: - Sleep Observer

    /// Registers an HKObserverQuery for sleep analysis so the dashboard refreshes
    /// automatically when Apple Watch syncs new sleep data to HealthKit.
    func observeSleepChanges(onChange: @escaping () -> Void) {
        guard let sleepType = HKObjectType.categoryType(forIdentifier: .sleepAnalysis) else { return }
        if let existing = sleepObserverQuery { store.stop(existing); sleepObserverQuery = nil }
        let query = HKObserverQuery(sampleType: sleepType, predicate: nil) { _, completionHandler, _ in
            onChange()
            completionHandler()
        }
        sleepObserverQuery = query
        store.execute(query)
        store.enableBackgroundDelivery(for: sleepType, frequency: .immediate) { _, _ in }
    }

    // MARK: - Queries

    private var startOfDay: Date { calendar.startOfDay(for: Date()) }

    private func sumToday(_ id: HKQuantityTypeIdentifier, unit: HKUnit) async throws -> Double {
        guard let type = HKObjectType.quantityType(forIdentifier: id) else { return 0 }
        let pred = HKQuery.predicateForSamples(withStart: startOfDay, end: Date(), options: .strictStartDate)
        return try await withCheckedThrowingContinuation { cont in
            let q = HKStatisticsQuery(quantityType: type, quantitySamplePredicate: pred, options: .cumulativeSum) { _, stats, err in
                if let err {
                    let ns = err as NSError
                    if ns.domain == HKErrorDomain && ns.code == HKError.Code.errorNoData.rawValue { cont.resume(returning: 0); return }
                    cont.resume(throwing: err); return
                }
                cont.resume(returning: stats?.sumQuantity()?.doubleValue(for: unit) ?? 0)
            }
            store.execute(q)
        }
    }

    private func latestQ(_ id: HKQuantityTypeIdentifier, unit: HKUnit) async throws -> (value: Double, date: Date)? {
        guard let type = HKObjectType.quantityType(forIdentifier: id) else { return nil }
        let sort = NSSortDescriptor(key: HKSampleSortIdentifierEndDate, ascending: false)
        return try await withCheckedThrowingContinuation { cont in
            let q = HKSampleQuery(sampleType: type, predicate: nil, limit: 1, sortDescriptors: [sort]) { _, samples, err in
                if let err {
                    let ns = err as NSError
                    if ns.domain == HKErrorDomain && ns.code == HKError.Code.errorNoData.rawValue { cont.resume(returning: nil); return }
                    cont.resume(throwing: err); return
                }
                guard let sample = samples?.first as? HKQuantitySample else { cont.resume(returning: nil); return }
                cont.resume(returning: (value: sample.quantity.doubleValue(for: unit), date: sample.endDate))
            }
            store.execute(q)
        }
    }

    private func sevenDayAvg(_ id: HKQuantityTypeIdentifier, unit: HKUnit) async throws -> Double? {
        guard let type = HKObjectType.quantityType(forIdentifier: id) else { return nil }
        let end   = Date()
        let start = calendar.date(byAdding: .day, value: -7, to: end) ?? end
        let pred  = HKQuery.predicateForSamples(withStart: start, end: end, options: .strictStartDate)
        return try await withCheckedThrowingContinuation { cont in
            let q = HKStatisticsQuery(quantityType: type, quantitySamplePredicate: pred, options: .discreteAverage) { _, stats, err in
                if let err {
                    let ns = err as NSError
                    if ns.domain == HKErrorDomain && ns.code == HKError.Code.errorNoData.rawValue { cont.resume(returning: nil); return }
                    cont.resume(throwing: err); return
                }
                cont.resume(returning: stats?.averageQuantity()?.doubleValue(for: unit))
            }
            store.execute(q)
        }
    }

    // MARK: - Permissions

    private var readTypes: Set<HKObjectType> {
        var qIds: [HKQuantityTypeIdentifier] = [
            // Activity
            .stepCount, .distanceWalkingRunning, .activeEnergyBurned, .basalEnergyBurned,
            .appleExerciseTime, .appleStandTime, .flightsClimbed, .distanceCycling,
            .distanceSwimming, .swimmingStrokeCount, .physicalEffort,
            // Mobility & Gait
            .walkingSpeed, .walkingStepLength, .walkingAsymmetryPercentage, .walkingDoubleSupportPercentage,
            .stairAscentSpeed, .stairDescentSpeed, .appleWalkingSteadiness, .sixMinuteWalkTestDistance,
            // Running
            .runningSpeed, .runningPower, .runningStrideLength,
            .runningVerticalOscillation, .runningGroundContactTime,
            // Heart & Vitals
            .heartRate, .restingHeartRate, .walkingHeartRateAverage, .heartRateVariabilitySDNN,
            .vo2Max, .heartRateRecoveryOneMinute,
            .oxygenSaturation, .respiratoryRate, .bloodPressureSystolic, .bloodPressureDiastolic,
            .bodyTemperature, .appleSleepingWristTemperature,
            // Body
            .bodyMass, .height, .bodyMassIndex, .bodyFatPercentage, .leanBodyMass,
            // Nutrition
            .dietaryEnergyConsumed, .dietaryWater, .dietaryProtein, .dietaryCarbohydrates,
            .dietaryFatTotal, .dietaryFiber, .dietarySugar, .dietaryFatSaturated,
            .dietarySodium, .dietaryCholesterol,
        ]

        if #available(iOS 17.2, *) { qIds.append(.timeInDaylight) }

        var types = Set<HKObjectType>(qIds.compactMap { HKObjectType.quantityType(forIdentifier: $0) })

        let catIds: [HKCategoryTypeIdentifier] = [.sleepAnalysis, .mindfulSession, .handwashingEvent]
        for cat in catIds {
            if let t = HKObjectType.categoryType(forIdentifier: cat) { types.insert(t) }
        }
        return types
    }

    // MARK: - Unit Helpers

    private var metUnit: HKUnit {
        HKUnit.kilocalorie().unitDivided(by: HKUnit.gramUnit(with: .kilo).unitMultiplied(by: HKUnit.hour()))
    }

    // MARK: - Formatters

    private func metric(_ id: String, _ title: String, _ value: String, _ subtitle: String, _ image: String, lastUpdated: Date? = nil, intradayPoints: [IntradayPoint] = []) -> HealthMetric {
        HealthMetric(id: id, title: title, value: value, subtitle: subtitle, systemImage: image, lastUpdated: lastUpdated, intradayPoints: intradayPoints)
    }

    private func fmtInt(_ v: Double) -> String {
        let f = NumberFormatter(); f.numberStyle = .decimal; f.maximumFractionDigits = 0
        return f.string(from: NSNumber(value: v)) ?? "\(Int(v))"
    }

    private func fmt(_ v: Double, d: Int) -> String {
        let f = NumberFormatter(); f.numberStyle = .decimal
        f.minimumFractionDigits = d == 0 ? 0 : 1; f.maximumFractionDigits = d
        return f.string(from: NSNumber(value: v)) ?? "\(v)"
    }

    private func fmtOpt(_ v: Double?, suffix: String, d: Int) -> String {
        guard let v else { return "No data" }
        return "\(fmt(v, d: d))\(suffix)"
    }

    private func fmtPct(_ v: Double?) -> String {
        guard let v else { return "No data" }
        return "\(fmt(v * 100, d: 1))%"
    }

    private func fmtDur(_ d: TimeInterval?) -> String {
        guard let d, d > 0 else { return "No data" }
        let h = Int(d) / 3600, m = (Int(d) % 3600) / 60
        if h == 0 { return "\(m)m" }
        if m == 0 { return "\(h)h" }
        return "\(h)h \(m)m"
    }

    // MARK: - Hourly Intraday Queries

    /// Fetches hourly cumulative sums for today (e.g. steps, active energy, exercise).
    private func hourlyTodaySums(_ id: HKQuantityTypeIdentifier, unit: HKUnit) async -> [IntradayPoint] {
        guard let type = HKObjectType.quantityType(forIdentifier: id) else { return [] }
        let start = startOfDay
        let end   = Date()
        let interval = DateComponents(hour: 1)
        let pred  = HKQuery.predicateForSamples(withStart: start, end: end, options: .strictStartDate)
        return await withCheckedContinuation { cont in
            let q = HKStatisticsCollectionQuery(quantityType: type, quantitySamplePredicate: pred, options: .cumulativeSum,
                                                anchorDate: start, intervalComponents: interval)
            q.initialResultsHandler = { _, results, _ in
                var points: [IntradayPoint] = []
                results?.enumerateStatistics(from: start, to: end) { stats, _ in
                    if let sum = stats.sumQuantity()?.doubleValue(for: unit), sum > 0 {
                        points.append(IntradayPoint(date: stats.startDate, value: sum))
                    }
                }
                cont.resume(returning: points)
            }
            store.execute(q)
        }
    }

    /// Fetches hourly discrete averages for today (e.g. heart rate, SpO₂).
    private func hourlyTodayAvg(_ id: HKQuantityTypeIdentifier, unit: HKUnit) async -> [IntradayPoint] {
        guard let type = HKObjectType.quantityType(forIdentifier: id) else { return [] }
        let start = startOfDay
        let end   = Date()
        let interval = DateComponents(hour: 1)
        let pred  = HKQuery.predicateForSamples(withStart: start, end: end, options: .strictStartDate)
        return await withCheckedContinuation { cont in
            let q = HKStatisticsCollectionQuery(quantityType: type, quantitySamplePredicate: pred, options: .discreteAverage,
                                                anchorDate: start, intervalComponents: interval)
            q.initialResultsHandler = { _, results, _ in
                var points: [IntradayPoint] = []
                results?.enumerateStatistics(from: start, to: end) { stats, _ in
                    if let avg = stats.averageQuantity()?.doubleValue(for: unit) {
                        points.append(IntradayPoint(date: stats.startDate, value: avg))
                    }
                }
                cont.resume(returning: points)
            }
            store.execute(q)
        }
    }
}
