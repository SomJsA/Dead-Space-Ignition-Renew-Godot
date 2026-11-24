#include "ds_xam_profile_compat/xam_profile_compat.h"

#include <cstdio>
#include <string>
#include <vector>

namespace {

using ds::xam_profile_compat::Config;
using ds::xam_profile_compat::ProfileSetting;
using ds::xam_profile_compat::ProfileSettingType;
using ds::xam_profile_compat::SaveRequest;
using ds::xam_profile_compat::SigninState;
using ds::xam_profile_compat::Status;
using ds::xam_profile_compat::StorageClass;
using ds::xam_profile_compat::StorageCandidate;
using ds::xam_profile_compat::XamProfileCompat;

int failures = 0;

void Check(bool condition, const char* message) {
  if (condition) {
    return;
  }
  std::fprintf(stderr, "FAIL: %s\n", message);
  ++failures;
}

Config MakeConfig(bool auto_sign_in = true) {
  Config config;
  config.user.auto_sign_in_locally = auto_sign_in;
  config.storage.push_back(StorageCandidate{
      .device_id = ds::xam_profile_compat::kPrivateStorageDeviceId,
      .storage_class = StorageClass::kApplicationPrivate,
      .root = "/data/user/0/com.hleig.xbox360/files/user",
      .writable = true,
      .report_to_guest = true,
  });
  return config;
}

void TestLocalSigninAndNoLive() {
  XamProfileCompat state(MakeConfig());
  Check(state.Start() == Status::kSuccess, "one local user starts");
  Check(state.GetSigninState(0) == SigninState::kSignedInLocally, "user0 is signed in locally");
  Check(state.GetSigninState(1) == SigninState::kNotSignedIn, "user1 is signed out");
  Check(state.GetSigninState(ds::xam_profile_compat::kUserIndexAny) ==
            SigninState::kNotSignedIn,
        "XUSER_INDEX_ANY does not name a seat");

  const auto info = state.GetSigninInfo(0);
  Check(info.status == Status::kSuccess, "signin info succeeds for user0");
  Check(info.xuid == ds::xam_profile_compat::kLocalUserXuid, "signin info exposes the fixed XUID");
  Check(info.signin_state == SigninState::kSignedInLocally, "signin info says local only");
  Check(state.GetSigninInfo(1).status == Status::kNoSuchUser, "signin info rejects user1");
  Check(!state.IsOnlineEnabled(), "online is disabled");
  Check(!state.IsLiveEnabled(), "Xbox Live is disabled");
  Check(state.MembershipTier() == 0, "no Live membership tier");

  std::uint64_t xuid = 0;
  Check(state.GetXuid(0, 3, xuid) == Status::kSuccess, "XUID query for offline profile succeeds");
  Check(xuid == ds::xam_profile_compat::kLocalUserXuid, "XUID query returns user0 XUID");
  xuid = 123;
  Check(state.GetXuid(0, 4, xuid) == Status::kNotLoggedOn, "live-only type mask is not advertised");
  Check(xuid == 0, "failed XUID query clears the output");
}

void TestSigninUiCompletionIsNotSplashExit() {
  XamProfileCompat state(MakeConfig(false));
  Check(state.Start() == Status::kNotLoggedOn, "manual sign-in starts signed out");
  Check(state.GetSigninState(0) == SigninState::kNotSignedIn, "manual sign-in exposes state 0");
  Check(state.CompleteSigninUi() == Status::kSuccess, "sign-in UI resolves without Xbox Live");
  Check(state.GetSigninState(0) == SigninState::kSignedInLocally, "sign-in UI completes locally");
  Check(state.IsReadyForProfile(), "profile becomes ready after local completion");
  Check(state.IsReadyForSaves(), "save storage becomes ready after local completion");
  Check(state.GetSigninState(1) == SigninState::kNotSignedIn, "sign-in UI still creates one user");
}

void TestSigninSurvivesMissingStorageButSavesDoNot() {
  Config config = MakeConfig();
  config.storage.clear();
  XamProfileCompat state(config);
  Check(state.Start() == Status::kDeviceNotConnected, "missing storage is reported");
  Check(state.IsReadyForProfile(), "local sign-in does not depend on save storage");
  Check(state.GetSigninState(0) == SigninState::kSignedInLocally,
        "user0 remains locally signed in without storage");
  Check(!state.IsReadyForSaves(), "saves stay unavailable without storage");
  Check(state.ProfileSettingsDirectory().empty(), "profile path is unavailable without storage");
}

void TestPrivateStorageSelection() {
  XamProfileCompat state(MakeConfig());
  Check(state.Start() == Status::kSuccess, "storage setup starts");
  Check(state.IsReadyForSaves(), "app-private storage is writable");

  for (const std::uint32_t requested : {0u, ds::xam_profile_compat::kPrivateStorageDeviceId}) {
    const auto selected = state.SelectStorage(requested);
    Check(selected.status == Status::kSuccess, "private storage selected for any/HDD request");
    Check(selected.storage.storage_class == StorageClass::kApplicationPrivate,
          "selected storage is application-private");
  }
  Check(state.SelectStorage(2).status == Status::kDeviceNotConnected,
        "removable storage is not exposed for writes");
  const auto devices = state.EnumerateStorage();
  Check(devices.size() == 1, "only one writable app-private device is enumerated");
}

void TestPathsAndSaveOwnership() {
  XamProfileCompat state(MakeConfig());
  Check(state.Start() == Status::kSuccess, "path test starts");
  Check(state.ProfileSettingsDirectory() ==
            std::filesystem::path(
                "/data/user/0/com.hleig.xbox360/files/user/58410A7B/profile/User"),
        "profile settings path uses title/profile/user");

  SaveRequest save;
  save.owner_xuid = 0;
  save.file_name = "slot0";
  auto path = state.ResolveSavePath(save);
  Check(path.status == Status::kSuccess, "unset save owner is replaced by user0");
  Check(path.package_path ==
            std::filesystem::path(
                "/data/user/0/com.hleig.xbox360/files/user/B13EBABEBABEBABE/58410A7B/00000001/slot0"),
        "save package path is deterministic");
  Check(path.header_path ==
            std::filesystem::path(
                "/data/user/0/com.hleig.xbox360/files/user/B13EBABEBABEBABE/58410A7B/Headers/"
                "00000001/slot0.header"),
        "save header path is deterministic");

  save.owner_xuid = UINT64_C(0x1111111111111111);
  Check(state.ResolveSavePath(save).status == Status::kAccessDenied,
        "foreign save owner is rejected");
  save.owner_xuid = 0;
  save.file_name = "../escape";
  Check(state.ResolveSavePath(save).status == Status::kInvalidArgument,
        "path traversal is rejected");
  save.file_name = "slot0";
  save.device_id = 2;
  Check(state.ResolveSavePath(save).status == Status::kDeviceNotConnected,
        "save cannot target game/removable storage");
}

void TestProfileSettings() {
  XamProfileCompat state(MakeConfig());
  Check(state.Start() == Status::kSuccess, "settings test starts");
  const std::vector<std::uint32_t> ids{0x10040002u, 0x63E83FFFu};
  auto empty = state.ReadProfileSettings(0, ids, std::nullopt);
  Check(empty.status == Status::kSuccess, "missing settings return success");
  Check(empty.settings.size() == 2 && empty.settings[0].type == ProfileSettingType::kUnset,
        "missing setting is reported unset");

  ProfileSetting binary;
  binary.setting_id = 0x63E83FFFu;
  binary.type = ProfileSettingType::kBinary;
  binary.bytes = {1, 2, 3, 4};
  Check(state.WriteProfileSetting(0, binary) == Status::kSuccess, "title setting writes");
  auto own = state.ReadProfileSettings(0, ids, std::nullopt);
  Check(own.settings[1].type == ProfileSettingType::kBinary, "binary setting type round trips");
  Check(own.settings[1].source == 2, "title-specific setting reports title source");
  Check(own.settings[1].bytes == binary.bytes, "binary setting bytes round trip");

  auto other_by_xuid =
      state.ReadProfileSettings(0, ids, std::optional<std::uint64_t>(UINT64_C(0x1234)));
  Check(other_by_xuid.status == Status::kSuccess, "foreign by-XUID read is not an API error");
  Check(other_by_xuid.settings[1].type == ProfileSettingType::kUnset,
        "foreign by-XUID read cannot see the local setting");
  Check(state.WriteProfileSetting(1, binary) == Status::kNoSuchUser,
        "settings cannot be written for a second user");
}

}  // namespace

int main() {
  TestLocalSigninAndNoLive();
  TestSigninUiCompletionIsNotSplashExit();
  TestSigninSurvivesMissingStorageButSavesDoNot();
  TestPrivateStorageSelection();
  TestPathsAndSaveOwnership();
  TestProfileSettings();
  if (failures != 0) {
    std::fprintf(stderr, "%d failure(s)\n", failures);
    return 1;
  }
  std::puts("all xam profile compatibility tests passed");
  return 0;
}
