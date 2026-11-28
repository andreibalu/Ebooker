#!/bin/bash
set -e

# Auto-versioning for Xcode Cloud
# - VERSION holds the marketing version: major.minor ("1.1") or major.minor.patch ("1.8.0")
# - Main builds:  VERSION as is (build N)
# - Dev builds:   major.minor.N when VERSION has two parts, else VERSION as is (build N).
#   App Store Connect rejects a marketing version with more than three numbers,
#   so a three-part VERSION never gets the build number appended.

VERSION_FILE="$CI_PRIMARY_REPOSITORY_PATH/VERSION"
BASE_VERSION=$(cat "$VERSION_FILE")

if [ "$CI_BRANCH" = "main" ] || [[ "$BASE_VERSION" == *.*.* ]]; then
    MARKETING_VERSION="$BASE_VERSION"
else
    MARKETING_VERSION="${BASE_VERSION}.${CI_BUILD_NUMBER}"
fi

echo "Setting version to $MARKETING_VERSION (build $CI_BUILD_NUMBER)"

PBXPROJ="$CI_PRIMARY_REPOSITORY_PATH/Pageless.xcodeproj/project.pbxproj"
sed -i '' "s/MARKETING_VERSION = .*;/MARKETING_VERSION = $MARKETING_VERSION;/g" "$PBXPROJ"
sed -i '' "s/CURRENT_PROJECT_VERSION = .*;/CURRENT_PROJECT_VERSION = $CI_BUILD_NUMBER;/g" "$PBXPROJ"
