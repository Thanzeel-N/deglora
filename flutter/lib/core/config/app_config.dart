/// Fixed De'glora identity; only endpoints vary by environment.
class AppConfig {
  AppConfig._();

  static const appName = "De'glora Cosmed";
  static const companyName = "De'glora Cosmed";
  // Preserve the existing mobile installation identity and stored data.
  static const applicationId = 'com.example.fieldwork';
  static const serverUrl = String.fromEnvironment('SERVER_URL',
      defaultValue: 'https://deglora.thanzeel.site');
  static const apiUrl = String.fromEnvironment('API_URL',
      defaultValue: 'https://deglora.thanzeel.site/api');
  static const logoAsset = 'assets/images/deglora-logo.webp';
}
