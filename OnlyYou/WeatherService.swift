import CoreLocation
import Foundation

struct WeatherInfo {
    let temperature: Double
    let weatherCode: Int

    var description: String { weatherCodeDescription(weatherCode) }
    var systemImage: String { weatherSystemImage(weatherCode) }
    var temperatureString: String { "\(Int(temperature.rounded()))°C" }

    func localizedDescription(isZh: Bool) -> String {
        guard isZh else { return description }
        return weatherCodeDescriptionZh(weatherCode)
    }
}

@MainActor
final class WeatherService: NSObject, ObservableObject {
    @Published var weather: WeatherInfo?

    private let locationManager = CLLocationManager()
    private var didFetch = false

    override init() {
        super.init()
        locationManager.delegate = self
        locationManager.desiredAccuracy = kCLLocationAccuracyKilometer
    }

    func requestWeather() {
        guard !didFetch else { return }
        switch locationManager.authorizationStatus {
        case .authorizedWhenInUse, .authorizedAlways:
            locationManager.requestLocation()
        case .notDetermined:
            locationManager.requestWhenInUseAuthorization()
        default:
            break
        }
    }

    private func fetchWeather(latitude: Double, longitude: Double) async {
        guard let url = URL(string: "https://api.open-meteo.com/v1/forecast?latitude=\(latitude)&longitude=\(longitude)&current_weather=true&temperature_unit=celsius") else { return }
        do {
            let (data, _) = try await URLSession.shared.data(from: url)
            let response = try JSONDecoder().decode(OpenMeteoResponse.self, from: data)
            let cw = response.currentWeather
            let info = WeatherInfo(temperature: cw.temperature, weatherCode: cw.weathercode)
            weather = info
            // Persist for GeminiService context
            UserDefaults.standard.set(info.temperatureString, forKey: "weatherTempString")
            UserDefaults.standard.set(info.description,       forKey: "weatherDescription")
            UserDefaults.standard.set(cw.weathercode,         forKey: "weatherCode")
            didFetch = true
        } catch {}
    }
}

extension WeatherService: CLLocationManagerDelegate {
    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        Task { @MainActor in
            if manager.authorizationStatus == .authorizedWhenInUse || manager.authorizationStatus == .authorizedAlways {
                manager.requestLocation()
            }
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let loc = locations.first else { return }
        Task { @MainActor in
            await fetchWeather(latitude: loc.coordinate.latitude, longitude: loc.coordinate.longitude)
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {}
}

private struct OpenMeteoResponse: Decodable {
    let currentWeather: CurrentWeather
    enum CodingKeys: String, CodingKey { case currentWeather = "current_weather" }
    struct CurrentWeather: Decodable {
        let temperature: Double
        let weathercode: Int
    }
}

private func weatherCodeDescription(_ code: Int) -> String {
    switch code {
    case 0:           return "Clear"
    case 1, 2:        return "Partly Cloudy"
    case 3:           return "Overcast"
    case 45, 48:      return "Foggy"
    case 51, 53, 55:  return "Drizzle"
    case 61, 63, 65:  return "Rainy"
    case 71, 73, 75:  return "Snowy"
    case 80, 81, 82:  return "Showers"
    case 95:          return "Thunderstorm"
    default:          return "Cloudy"
    }
}

private func weatherCodeDescriptionZh(_ code: Int) -> String {
    switch code {
    case 0:           return "晴天"
    case 1, 2:        return "多云"
    case 3:           return "阴天"
    case 45, 48:      return "大雾"
    case 51, 53, 55:  return "毛毛雨"
    case 61, 63, 65:  return "雨天"
    case 71, 73, 75:  return "下雪"
    case 80, 81, 82:  return "阵雨"
    case 95:          return "雷暴"
    default:          return "多云"
    }
}

private func weatherSystemImage(_ code: Int) -> String {
    switch code {
    case 0:           return "sun.max.fill"
    case 1, 2:        return "cloud.sun.fill"
    case 3:           return "cloud.fill"
    case 45, 48:      return "cloud.fog.fill"
    case 51, 53, 55,
         61, 63, 65:  return "cloud.rain.fill"
    case 71, 73, 75:  return "cloud.snow.fill"
    case 80, 81, 82:  return "cloud.heavyrain.fill"
    case 95:          return "cloud.bolt.fill"
    default:          return "cloud.fill"
    }
}
