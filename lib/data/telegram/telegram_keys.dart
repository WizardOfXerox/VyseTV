// VyseTV's Telegram app key (api_id and api_hash).
//
// PLACEHOLDER: Telegram lets an app sign people in only with a key of its own, registered once
// by the developer:
//   1. Sign in at https://my.telegram.org with the phone number of the Telegram account that
//      will own the key, open "API development tools" and fill in the form (App title: VyseTV,
//      Short name: vysetv, Platform: Other; URL and description can stay empty).
//   2. It shows "App api_id" (a number) and "App api_hash" (32 letters and digits).
//   3. Build with them:
//        flutter build <target> --dart-define=VYSE_TELEGRAM_API_ID=<api_id> --dart-define=VYSE_TELEGRAM_API_HASH=<api_hash>
//      (or write them into the two placeholders below on the build machine only: this
//      repository is published, and a key in it is everyone's).
// Never use another app's key (Telegram Desktop's, an example's): Telegram limits those and
// may block the accounts that sign in with them.
//
// A build without a key still has the Telegram page: it asks for the person's own key
// (Settings > Telegram > Your own app key), as other apps that stream from Telegram do.

/// PLACEHOLDER: VyseTV's api_id from my.telegram.org (0: none in this build).
const telegramApiIdPlaceholder = 0;

/// PLACEHOLDER: VyseTV's api_hash from my.telegram.org ('': none in this build).
const telegramApiHashPlaceholder = '';

/// The key this build was made with.
const builtInTelegramApiId = int.fromEnvironment('VYSE_TELEGRAM_API_ID', defaultValue: telegramApiIdPlaceholder);
const builtInTelegramApiHash = String.fromEnvironment('VYSE_TELEGRAM_API_HASH', defaultValue: telegramApiHashPlaceholder);

/// Whether this build carries a key of its own.
bool get hasBuiltInTelegramKey => builtInTelegramApiId > 0 && builtInTelegramApiHash.length == 32;
