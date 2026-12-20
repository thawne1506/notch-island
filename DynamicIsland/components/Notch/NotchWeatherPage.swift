/*
 * Atoll (DynamicIsland)
 * Copyright (C) 2024-2026 Atoll Contributors
 *
 * This program is free software: you can redistribute it and/or modify
 * it under the terms of the GNU General Public License as published by
 * the Free Software Foundation, either version 3 of the License, or
 * (at your option) any later version.
 */

import AppKit
import CoreLocation
import Defaults
import SwiftUI

// MARK: - Places

/// A city the user added to the weather page.
struct WeatherPlace: Codable, Equatable, Identifiable, Defaults.Serializable {
    let id: String
    let name: String
    /// "Region, Country", for telling same-named cities apart.
    let detail: String
    let latitude: Double
    let longitude: Double
}

extension Defaults.Keys {
    static let notchWeatherPlaces = Key<[WeatherPlace]>("notchWeatherPlaces", default: [])
    /// `currentLocationID`, or the id of one of `notchWeatherPlaces`.
    static let notchWeatherSelectedPlaceID = Key<String>("notchWeatherSelectedPlaceID", default: NotchWeatherManager.currentLocationID)
}

// MARK: - Model

struct NotchForecast: Equatable {
    struct Hour: Equatable, Identifiable {
        let date: Date
        let temperature: Double
        let code: Int
        let isDay: Bool
        var id: Date { date }
    }

    struct Day: Equatable, Identifiable {
        let date: Date
        let code: Int
        let high: Double
        let low: Double
        var id: Date { date }
    }

    var city: String?
    let temperature: Double
    let code: Int
    let isDay: Bool
    let hours: [Hour]
    let days: [Day]
    let timeZone: TimeZone
    let fetchedAt: Date

    var high: Double? { days.first?.high }
    var low: Double? { days.first?.low }
}

// MARK: - Manager

/// Weather for the Home tab's weather page, from Open-Meteo (free, no key),
/// the lock screen's weather source: now, the next hours and the next days,
/// for the Mac's own location or a city the user picked.
@MainActor
final class NotchWeatherManager: ObservableObject {
    static let shared = NotchWeatherManager()
    static let currentLocationID = "current"

    enum State: Equatable {
        case idle
        case loading
        case loaded(NotchForecast)
        case failed
    }

    @Published private(set) var state: State = .idle
    @Published private(set) var places: [WeatherPlace] = Defaults[.notchWeatherPlaces]
    @Published private(set) var selectedID: String = Defaults[.notchWeatherSelectedPlaceID]

    /// Weather moves slowly; a quarter hour keeps it current without asking
    /// on every swipe.
    private let freshness: TimeInterval = 15 * 60
    private var cache: [String: NotchForecast] = [:]
    private var task: Task<Void, Never>?
    private let locator = CurrentLocationProvider()
    private let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 10
        configuration.timeoutIntervalForResource = 15
        return URLSession(configuration: configuration)
    }()

    private init() {
        // A place removed elsewhere must not stay selected.
        if selectedID != Self.currentLocationID, !places.contains(where: { $0.id == selectedID }) {
            selectedID = Self.currentLocationID
        }
    }

    var forecast: NotchForecast? {
        if case let .loaded(forecast) = state { return forecast }
        return nil
    }

    var selectedPlace: WeatherPlace? {
        places.first { $0.id == selectedID }
    }

    // MARK: Choosing a place

    func select(_ id: String) {
        guard id != selectedID else { return }
        selectedID = id
        Defaults[.notchWeatherSelectedPlaceID] = id
        task?.cancel()
        task = nil
        if let cached = cache[id] {
            state = .loaded(cached)
        } else {
            state = .loading
        }
        refreshIfStale()
    }

    func add(_ place: WeatherPlace) {
        if let existing = places.first(where: { abs($0.latitude - place.latitude) < 0.01 && abs($0.longitude - place.longitude) < 0.01 }) {
            select(existing.id)
            return
        }
        places.append(place)
        Defaults[.notchWeatherPlaces] = places
        select(place.id)
    }

    func remove(_ id: String) {
        places.removeAll { $0.id == id }
        Defaults[.notchWeatherPlaces] = places
        cache[id] = nil
        if selectedID == id { select(Self.currentLocationID) }
    }

    /// Cities matching what the user typed, from Open-Meteo's geocoder.
    func search(_ query: String) async -> [WeatherPlace] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 2 else { return [] }
        var components = URLComponents(string: "https://geocoding-api.open-meteo.com/v1/search")
        components?.queryItems = [
            URLQueryItem(name: "name", value: trimmed),
            URLQueryItem(name: "count", value: "8"),
            URLQueryItem(name: "language", value: Locale.current.language.languageCode?.identifier ?? "en"),
            URLQueryItem(name: "format", value: "json"),
        ]
        guard let url = components?.url,
              let (data, _) = try? await session.data(from: url),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let results = json["results"] as? [[String: Any]]
        else { return [] }

        return results.compactMap { result in
            guard let name = result["name"] as? String,
                  let latitude = result["latitude"] as? Double,
                  let longitude = result["longitude"] as? Double
            else { return nil }
            let detail = [result["admin1"] as? String, result["country"] as? String]
                .compactMap { $0 }
                .filter { !$0.isEmpty && $0 != name }
                .joined(separator: ", ")
            return WeatherPlace(id: UUID().uuidString, name: name, detail: detail, latitude: latitude, longitude: longitude)
        }
    }

    // MARK: Loading

    func refreshIfStale() {
        if let cached = cache[selectedID] {
            if state != .loaded(cached) { state = .loaded(cached) }
            if Date().timeIntervalSince(cached.fetchedAt) < freshness { return }
        }
        refresh()
    }

    func refresh() {
        guard task == nil else { return }
        let id = selectedID
        if cache[id] == nil { state = .loading }
        task = Task { [weak self] in
            guard let self else { return }
            let result = await self.load(id)
            guard !Task.isCancelled, self.selectedID == id else { return }
            if let result {
                self.cache[id] = result
                self.state = .loaded(result)
            } else if self.cache[id] == nil {
                self.state = .failed
            }
            self.task = nil
        }
    }

    private func load(_ id: String) async -> NotchForecast? {
        var location: CLLocation?
        var city: String?

        if let place = places.first(where: { $0.id == id }) {
            location = CLLocation(latitude: place.latitude, longitude: place.longitude)
            city = place.name
        } else {
            location = await locator.currentLocation()
            if location == nil, let approximate = await approximateLocation() {
                // Location Services off or not allowed: the network's area.
                location = approximate.location
                city = approximate.name
            }
        }
        guard let location else { return nil }

        async let forecast = fetchForecast(at: location)
        if city == nil {
            city = await cityName(for: location)
        }
        guard var result = await forecast else { return nil }
        result.city = city
        return result
    }

    private func fetchForecast(at location: CLLocation) async -> NotchForecast? {
        let unit = Defaults[.lockScreenWeatherTemperatureUnit]
        var components = URLComponents(string: "https://api.open-meteo.com/v1/forecast")
        var items = [
            URLQueryItem(name: "latitude", value: String(format: "%.4f", location.coordinate.latitude)),
            URLQueryItem(name: "longitude", value: String(format: "%.4f", location.coordinate.longitude)),
            URLQueryItem(name: "current", value: "temperature_2m,weather_code,is_day"),
            URLQueryItem(name: "hourly", value: "temperature_2m,weather_code,is_day"),
            URLQueryItem(name: "daily", value: "weather_code,temperature_2m_max,temperature_2m_min"),
            URLQueryItem(name: "forecast_days", value: "7"),
            URLQueryItem(name: "timezone", value: "auto"),
        ]
        if let parameter = unit.openMeteoTemperatureParameter {
            items.append(URLQueryItem(name: "temperature_unit", value: parameter))
        }
        components?.queryItems = items
        guard let url = components?.url,
              let (data, response) = try? await session.data(from: url),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let payload = try? JSONDecoder().decode(OpenMeteoForecastPayload.self, from: data),
              let current = payload.current
        else { return nil }

        let timeZone = TimeZone(identifier: payload.timezone ?? "")
            ?? TimeZone(secondsFromGMT: payload.utcOffsetSeconds ?? 0)
            ?? .current
        let hourParser = Self.parser("yyyy-MM-dd'T'HH:mm", timeZone)
        let dayParser = Self.parser("yyyy-MM-dd", timeZone)

        // From the hour now under way: Open-Meteo's hours start at midnight.
        let thisHour = Date().addingTimeInterval(-3600)
        var hours: [NotchForecast.Hour] = []
        if let hourly = payload.hourly {
            for index in hourly.time.indices {
                guard let date = hourParser.date(from: hourly.time[index]), date > thisHour,
                      let temperature = hourly.temperature[safe: index] ?? nil
                else { continue }
                hours.append(.init(
                    date: date,
                    temperature: temperature,
                    code: (hourly.weatherCode[safe: index] ?? nil) ?? 0,
                    isDay: ((hourly.isDay[safe: index] ?? nil) ?? 1) == 1
                ))
                if hours.count == 6 { break }
            }
        }

        var days: [NotchForecast.Day] = []
        if let daily = payload.daily {
            for index in daily.time.indices {
                guard let date = dayParser.date(from: daily.time[index]),
                      let high = daily.max[safe: index] ?? nil,
                      let low = daily.min[safe: index] ?? nil
                else { continue }
                days.append(.init(date: date, code: (daily.weatherCode[safe: index] ?? nil) ?? 0, high: high, low: low))
            }
        }

        return NotchForecast(
            city: nil,
            temperature: current.temperature ?? 0,
            code: current.weatherCode ?? 0,
            isDay: (current.isDay ?? 1) == 1,
            hours: hours,
            days: days,
            timeZone: timeZone,
            fetchedAt: Date()
        )
    }

    private static func parser(_ format: String, _ timeZone: TimeZone) -> DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = timeZone
        formatter.dateFormat = format
        return formatter
    }

    private func cityName(for location: CLLocation) async -> String? {
        let placemark = try? await CLGeocoder().reverseGeocodeLocation(location).first
        return placemark?.locality ?? placemark?.subAdministrativeArea ?? placemark?.administrativeArea
    }

    /// The network's area, from wttr.in (the lock screen's other source).
    private func approximateLocation() async -> (location: CLLocation, name: String?)? {
        guard let url = URL(string: "https://wttr.in/?format=j1"),
              let (data, _) = try? await session.data(from: url),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let area = (json["nearest_area"] as? [[String: Any]])?.first,
              let latitude = Double(area["latitude"] as? String ?? ""),
              let longitude = Double(area["longitude"] as? String ?? "")
        else { return nil }
        let name = (area["areaName"] as? [[String: Any]])?.first?["value"] as? String
        return (CLLocation(latitude: latitude, longitude: longitude), name)
    }
}

private extension Array {
    subscript(safe index: Int) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}

/// The Mac's own position, for "Current Location". Asks for permission the
/// first time, and gives up after a few seconds rather than leave the page
/// spinning when Location Services cannot find a fix.
@MainActor
private final class CurrentLocationProvider: NSObject, CLLocationManagerDelegate {
    private let manager = CLLocationManager()
    private var waiting: [CheckedContinuation<CLLocation?, Never>] = []
    private var last: CLLocation?

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyKilometer
    }

    func currentLocation() async -> CLLocation? {
        if let last, abs(last.timestamp.timeIntervalSinceNow) < 30 * 60 { return last }

        switch manager.authorizationStatus {
        case .notDetermined:
            manager.requestWhenInUseAuthorization()
        case .denied, .restricted:
            return nil
        default:
            break
        }

        manager.requestLocation()
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(8))
            self?.finish(with: nil)
        }
        return await withCheckedContinuation { waiting.append($0) }
    }

    private func finish(with location: CLLocation?) {
        if let location { last = location }
        let pending = waiting
        waiting.removeAll()
        pending.forEach { $0.resume(returning: location ?? last) }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        let location = locations.last
        Task { @MainActor in self.finish(with: location) }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        Task { @MainActor in self.finish(with: nil) }
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        Task { @MainActor in
            let status = manager.authorizationStatus
            if status == .denied || status == .restricted {
                self.finish(with: nil)
            } else if status == .authorizedAlways || !self.waiting.isEmpty {
                manager.requestLocation()
            }
        }
    }
}

private struct OpenMeteoForecastPayload: Decodable {
    struct Current: Decodable {
        let temperature: Double?
        let weatherCode: Int?
        let isDay: Int?
        enum CodingKeys: String, CodingKey {
            case temperature = "temperature_2m"
            case weatherCode = "weather_code"
            case isDay = "is_day"
        }
    }

    struct Hourly: Decodable {
        let time: [String]
        let temperature: [Double?]
        let weatherCode: [Int?]
        let isDay: [Int?]
        enum CodingKeys: String, CodingKey {
            case time
            case temperature = "temperature_2m"
            case weatherCode = "weather_code"
            case isDay = "is_day"
        }
    }

    struct Daily: Decodable {
        let time: [String]
        let weatherCode: [Int?]
        let max: [Double?]
        let min: [Double?]
        enum CodingKeys: String, CodingKey {
            case time
            case weatherCode = "weather_code"
            case max = "temperature_2m_max"
            case min = "temperature_2m_min"
        }
    }

    let timezone: String?
    let utcOffsetSeconds: Int?
    let current: Current?
    let hourly: Hourly?
    let daily: Daily?

    enum CodingKeys: String, CodingKey {
        case timezone
        case utcOffsetSeconds = "utc_offset_seconds"
        case current, hourly, daily
    }
}

// MARK: - Page

/// The Home tab's weather page: the place, now and the next hours on the
/// left, the next days on the right, over a sky that follows the conditions
/// and the time of day. The place name opens the location picker.
struct NotchWeatherPage: View {
    @ObservedObject private var weather = NotchWeatherManager.shared
    @EnvironmentObject private var vm: DynamicIslandViewModel
    @State private var isPickerPresented = false
    @State private var popoverToken = UUID()

    /// Today and the four days after it: as many as fit the page's height.
    private let dayCount = 5

    var body: some View {
        // No card of its own: the sky is the notch's background while this
        // page is on screen (see `NotchWeatherSky` in ContentView).
        content
            .padding(.horizontal, 6)
            .padding(.vertical, 4)
            .foregroundStyle(.white)
        .onAppear { weather.refreshIfStale() }
        .onChange(of: isPickerPresented) { _, presented in
            // Keeps the notch open while the picker is up, like the other popovers.
            vm.setMediaOutputPopoverActive(presented, token: popoverToken)
        }
        .onDisappear {
            vm.setMediaOutputPopoverActive(false, token: popoverToken)
        }
    }

    @ViewBuilder
    private var content: some View {
        switch weather.state {
        case let .loaded(forecast):
            HStack(alignment: .top, spacing: 16) {
                currentColumn(forecast)
                    .frame(maxWidth: .infinity)
                Rectangle()
                    .fill(.white.opacity(0.18))
                    .frame(width: 1)
                    .padding(.vertical, 2)
                dailyColumn(forecast)
                    .frame(maxWidth: .infinity)
            }
        case .failed:
            VStack(spacing: 6) {
                placeButton(title: weather.selectedPlace?.name ?? String(localized: "Current Location"))
                Image(systemName: "cloud.slash")
                    .font(.system(size: 18, weight: .medium))
                Text("Weather unavailable")
                    .font(.system(size: 13, weight: .semibold))
                Button("Try Again") { weather.refresh() }
                    .buttonStyle(.plain)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.75))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .idle, .loading:
            VStack(spacing: 8) {
                placeButton(title: weather.selectedPlace?.name ?? String(localized: "Current Location"))
                ProgressView().controlSize(.small)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    // MARK: Now and the next hours

    private func currentColumn(_ forecast: NotchForecast) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 0) {
                    placeButton(title: forecast.city ?? String(localized: "My Location"))
                    Text(Self.degrees(forecast.temperature))
                        .font(.system(size: 34, weight: .light))
                        .monospacedDigit()
                }

                Spacer(minLength: 8)

                VStack(alignment: .trailing, spacing: 2) {
                    Image(systemName: Self.symbol(code: forecast.code, isDay: forecast.isDay))
                        .symbolRenderingMode(.multicolor)
                        .font(.system(size: 17))
                        .frame(height: 20)
                    Text(OpenMeteoSymbolMapper.mapping(for: forecast.code).description)
                        .font(.system(size: 12, weight: .semibold))
                        .lineLimit(1)
                    if let high = forecast.high, let low = forecast.low {
                        Text("H:\(Self.degrees(high)) L:\(Self.degrees(low))")
                            .font(.system(size: 12, weight: .medium))
                            .monospacedDigit()
                    }
                }
            }

            Spacer(minLength: 0)

            HStack(spacing: 0) {
                ForEach(Array(forecast.hours.enumerated()), id: \.element.id) { index, hour in
                    VStack(spacing: 3) {
                        Text(index == 0 ? String(localized: "Now") : Self.hourLabel(hour.date, in: forecast.timeZone))
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.85))
                            .lineLimit(1)
                        Image(systemName: Self.symbol(code: hour.code, isDay: hour.isDay))
                            .symbolRenderingMode(.multicolor)
                            .font(.system(size: 14))
                            .frame(height: 18)
                        Text(Self.degrees(hour.temperature))
                            .font(.system(size: 13, weight: .semibold))
                            .monospacedDigit()
                    }
                    .frame(maxWidth: .infinity)
                }
            }
        }
    }

    /// The place's name, with the arrow Weather puts beside the current
    /// location. Clicking it opens the picker.
    private func placeButton(title: String) -> some View {
        Button {
            isPickerPresented.toggle()
        } label: {
            HStack(spacing: 4) {
                Text(title)
                    .font(.system(size: 13, weight: .semibold))
                    .lineLimit(1)
                if weather.selectedID == NotchWeatherManager.currentLocationID {
                    Image(systemName: "location.fill")
                        .font(.system(size: 8, weight: .semibold))
                }
                Image(systemName: "chevron.down")
                    .font(.system(size: 8, weight: .bold))
                    .opacity(0.7)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Choose location")
        .popover(isPresented: $isPickerPresented, arrowEdge: .bottom) {
            WeatherLocationPicker { isPickerPresented = false }
        }
    }

    // MARK: The next days

    private func dailyColumn(_ forecast: NotchForecast) -> some View {
        let days = Array(forecast.days.prefix(dayCount))
        // One scale for every row, so the bars line up the way Weather's do.
        let lowest = days.map(\.low).min() ?? 0
        let highest = days.map(\.high).max() ?? 1

        return VStack(spacing: 0) {
            ForEach(Array(days.enumerated()), id: \.element.id) { index, day in
                HStack(spacing: 8) {
                    Text(index == 0 ? String(localized: "Today") : Self.weekday(day.date, in: forecast.timeZone))
                        .font(.system(size: 12, weight: .semibold))
                        .frame(width: 44, alignment: .leading)
                        .lineLimit(1)
                    Image(systemName: Self.symbol(code: day.code, isDay: true))
                        .symbolRenderingMode(.multicolor)
                        .font(.system(size: 13))
                        .frame(width: 22)
                    Text(Self.degrees(day.low))
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.6))
                        .monospacedDigit()
                        .frame(width: 30, alignment: .trailing)
                    TemperatureRangeBar(
                        low: day.low,
                        high: day.high,
                        lowest: lowest,
                        highest: highest,
                        current: index == 0 ? forecast.temperature : nil
                    )
                    .frame(height: 4)
                    Text(Self.degrees(day.high))
                        .font(.system(size: 12, weight: .semibold))
                        .monospacedDigit()
                        .frame(width: 30, alignment: .trailing)
                }
                .frame(maxHeight: .infinity)
            }
        }
    }

    // MARK: Sky

    /// Clear day blue, grey under cloud, slate in rain or snow, deep blue at night.
    static func skyColors(code: Int, isDay: Bool) -> [Color] {
        let wet = [51, 53, 55, 56, 57, 61, 63, 65, 66, 67, 71, 73, 75, 77, 80, 81, 82, 85, 86, 95, 96, 99].contains(code)
        let cloudy = [3, 45, 48].contains(code)
        switch (isDay, wet, cloudy) {
        case (true, true, _):
            return [Color(red: 0.36, green: 0.43, blue: 0.52), Color(red: 0.22, green: 0.27, blue: 0.35)]
        case (true, false, true):
            return [Color(red: 0.50, green: 0.58, blue: 0.67), Color(red: 0.33, green: 0.40, blue: 0.49)]
        case (true, false, false):
            return [Color(red: 0.24, green: 0.52, blue: 0.86), Color(red: 0.36, green: 0.66, blue: 0.93)]
        case (false, true, _):
            return [Color(red: 0.13, green: 0.16, blue: 0.24), Color(red: 0.09, green: 0.11, blue: 0.17)]
        case (false, false, _):
            return [Color(red: 0.06, green: 0.10, blue: 0.24), Color(red: 0.16, green: 0.20, blue: 0.40)]
        }
    }

    // MARK: Formatting

    static func symbol(code: Int, isDay: Bool) -> String {
        symbolAdjustedForDaylight(OpenMeteoSymbolMapper.mapping(for: code).symbol, isDaytime: isDay)
    }

    static func degrees(_ value: Double) -> String {
        "\(Int(value.rounded()))°"
    }

    static func hourLabel(_ date: Date, in timeZone: TimeZone) -> String {
        let formatter = DateFormatter()
        formatter.timeZone = timeZone
        // "j" is the locale's own hour: "14" in most places, "2 PM" in the US.
        formatter.setLocalizedDateFormatFromTemplate("j")
        return formatter.string(from: date)
    }

    static func weekday(_ date: Date, in timeZone: TimeZone) -> String {
        let formatter = DateFormatter()
        formatter.timeZone = timeZone
        formatter.setLocalizedDateFormatFromTemplate("EEE")
        return formatter.string(from: date)
    }
}

/// Weather's day bar: a track spanning the week's coldest to warmest, with
/// the day's own range coloured by how warm it is, and a dot for now on today.
private struct TemperatureRangeBar: View {
    let low: Double
    let high: Double
    let lowest: Double
    let highest: Double
    let current: Double?

    var body: some View {
        GeometryReader { geometry in
            let span = max(highest - lowest, 1)
            let width = geometry.size.width
            let start = (low - lowest) / span * width
            let end = (high - lowest) / span * width

            ZStack(alignment: .leading) {
                Capsule().fill(.white.opacity(0.18))
                Capsule()
                    .fill(LinearGradient(
                        colors: [Self.color(for: low), Self.color(for: high)],
                        startPoint: .leading,
                        endPoint: .trailing
                    ))
                    .frame(width: max(end - start, 4))
                    .offset(x: start)
                if let current {
                    let x = (min(max(current, lowest), highest) - lowest) / span * width
                    Circle()
                        .fill(.white)
                        .overlay(Circle().stroke(.black.opacity(0.25), lineWidth: 1))
                        .frame(width: 6, height: 6)
                        .offset(x: min(max(x - 3, 0), width - 6))
                }
            }
        }
    }

    /// Blue when freezing through green and yellow to red in the heat, in °C;
    /// a Fahrenheit reading is converted first.
    static func color(for value: Double) -> Color {
        let celsius = Defaults[.lockScreenWeatherTemperatureUnit] == .fahrenheit ? (value - 32) * 5 / 9 : value
        switch celsius {
        case ..<0: return Color(red: 0.35, green: 0.62, blue: 1.0)
        case ..<10: return Color(red: 0.36, green: 0.82, blue: 0.95)
        case ..<18: return Color(red: 0.45, green: 0.85, blue: 0.55)
        case ..<25: return Color(red: 0.98, green: 0.84, blue: 0.30)
        case ..<32: return Color(red: 1.0, green: 0.60, blue: 0.22)
        default: return Color(red: 1.0, green: 0.36, blue: 0.28)
        }
    }
}

// MARK: - Location picker

/// Current Location, the saved cities, and a search for more -- the list
/// Weather keeps of your places.
private struct WeatherLocationPicker: View {
    @ObservedObject private var weather = NotchWeatherManager.shared
    var dismiss: () -> Void

    @State private var query = ""
    @State private var results: [WeatherPlace] = []
    @State private var isSearching = false
    @State private var hoveredID: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Weather Location")
                .font(.callout.weight(.semibold))

            VStack(spacing: 2) {
                row(
                    id: NotchWeatherManager.currentLocationID,
                    icon: "location.fill",
                    title: String(localized: "Current Location"),
                    detail: nil,
                    removable: false
                )
                ForEach(weather.places) { place in
                    row(id: place.id, icon: "mappin.and.ellipse", title: place.name, detail: place.detail, removable: true)
                }
            }

            Divider()

            WeatherSearchField(text: $query, placeholder: String(localized: "Search for a city"))
                .frame(height: 24)

            if isSearching {
                ProgressView().controlSize(.small)
                    .frame(maxWidth: .infinity)
            } else if !results.isEmpty {
                VStack(spacing: 2) {
                    ForEach(results) { place in
                        Button {
                            weather.add(place)
                            dismiss()
                        } label: {
                            HStack(spacing: 8) {
                                Image(systemName: "plus.circle")
                                    .foregroundStyle(Color.accentColor)
                                VStack(alignment: .leading, spacing: 0) {
                                    Text(place.name).foregroundStyle(.primary)
                                    if !place.detail.isEmpty {
                                        Text(place.detail)
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                }
                                Spacer()
                            }
                            .lineLimit(1)
                            .padding(.vertical, 4)
                            .padding(.horizontal, 8)
                            .background(
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .fill(hoveredID == "result-\(place.id)" ? Color.primary.opacity(0.08) : .clear)
                            )
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .onHover { hoveredID = $0 ? "result-\(place.id)" : nil }
                    }
                }
            } else if query.trimmingCharacters(in: .whitespaces).count >= 2 {
                Text("No matching places")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity)
            }
        }
        .frame(width: 260)
        .padding(14)
        // Waits for a pause in the typing before asking the geocoder.
        .task(id: query) {
            let trimmed = query.trimmingCharacters(in: .whitespaces)
            guard trimmed.count >= 2 else {
                results = []
                isSearching = false
                return
            }
            try? await Task.sleep(for: .milliseconds(350))
            guard !Task.isCancelled else { return }
            isSearching = true
            let found = await weather.search(trimmed)
            guard !Task.isCancelled else { return }
            results = found
            isSearching = false
        }
    }

    private func row(id: String, icon: String, title: String, detail: String?, removable: Bool) -> some View {
        let isSelected = weather.selectedID == id
        return HStack(spacing: 8) {
            Button {
                weather.select(id)
                dismiss()
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: icon)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(isSelected ? Color.accentColor : .secondary)
                        .frame(width: 16)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(title).foregroundStyle(.primary)
                        if let detail, !detail.isEmpty {
                            Text(detail)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .lineLimit(1)
                    Spacer()
                    if isSelected {
                        Image(systemName: "checkmark")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(Color.accentColor)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if removable && hoveredID == id {
                Button {
                    weather.remove(id)
                } label: {
                    Image(systemName: "minus.circle.fill")
                        .foregroundStyle(.red)
                }
                .buttonStyle(.plain)
                .help("Remove")
            }
        }
        .padding(.vertical, 5)
        .padding(.horizontal, 8)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(isSelected ? Color.primary.opacity(0.1) : (hoveredID == id ? Color.primary.opacity(0.05) : .clear))
        )
        .onHover { inside in
            if inside { hoveredID = id } else if hoveredID == id { hoveredID = nil }
        }
    }
}

/// A native search field that can take typing from inside the notch.
///
/// The notch is a non-activating panel, so a click alone leaves the keyboard
/// with the app in front; the field activates Atoll and makes its popover
/// key before it starts editing, as the sleep timer's fields do.
private struct WeatherSearchField: NSViewRepresentable {
    @Binding var text: String
    let placeholder: String

    func makeCoordinator() -> Coordinator { Coordinator(text: $text) }

    func makeNSView(context: Context) -> ActivatingSearchField {
        let field = ActivatingSearchField()
        field.placeholderString = placeholder
        field.delegate = context.coordinator
        field.controlSize = .regular
        field.sendsSearchStringImmediately = true
        return field
    }

    func updateNSView(_ nsView: ActivatingSearchField, context: Context) {
        context.coordinator.text = $text
        if nsView.stringValue != text { nsView.stringValue = text }
    }

    final class Coordinator: NSObject, NSSearchFieldDelegate {
        var text: Binding<String>
        init(text: Binding<String>) { self.text = text }

        func controlTextDidChange(_ obj: Notification) {
            guard let field = obj.object as? NSSearchField else { return }
            text.wrappedValue = field.stringValue
        }
    }

    final class ActivatingSearchField: NSSearchField {
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

        override func mouseDown(with event: NSEvent) {
            if !NSApp.isActive {
                NSApp.activate(ignoringOtherApps: true)
            }
            window?.makeKey()
            super.mouseDown(with: event)
        }
    }
}

/// The sky gradient for the current weather, used as the open notch's
/// background while the weather page is on screen.
struct NotchWeatherSky: View {
    @ObservedObject private var weather = NotchWeatherManager.shared
    /// Starts black at the top, so the notch still meets the camera housing.
    var fadesIntoNotch = false

    var body: some View {
        let colors: [Color]
        if let forecast = weather.forecast {
            colors = NotchWeatherPage.skyColors(code: forecast.code, isDay: forecast.isDay)
        } else {
            colors = [Color(red: 0.20, green: 0.30, blue: 0.45), Color(red: 0.12, green: 0.18, blue: 0.30)]
        }
        let stops: [Gradient.Stop] = fadesIntoNotch
            ? [.init(color: .black, location: 0), .init(color: colors[0], location: 0.28), .init(color: colors[1], location: 1)]
            : [.init(color: colors[0], location: 0), .init(color: colors[1], location: 1)]
        return LinearGradient(stops: stops, startPoint: .top, endPoint: .bottom)
            .animation(.smooth(duration: 0.6), value: colors)
    }
}
