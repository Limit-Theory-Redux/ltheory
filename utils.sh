# Create a macOS app bundle in the destination directory (default: 'bin').
function create_app_bundle {
    local destination
    destination="${1:-bin}"

    echo "Creating app bundle './${destination}/Meridian.app'"

    rm -rf "$destination/Meridian.app"
    mkdir -p "$destination/Meridian.app/Contents/Resources"
    mkdir -p "$destination/Meridian.app/Contents/MacOS"
    cp "res/images/meridian_icon.icns" "$destination/Meridian.app/Contents/Resources/meridian.icns"

    cat > "$destination/Meridian.app/Contents/Info.plist" << EOF
    {
        CFBundleName = "Meridian";
        CFBundleDisplayName = "Meridian";
        CFBundleIdentifier = "org.Meridian.Meridian";
        CFBundleVersion = "$PHX_VERSION";
        CFBundleShortVersionString = "$PHX_VERSION";
        CFBundleInfoDictionaryVersion = "6.0";
        CFBundlePackageType = APPL;
        CFBundleSignature = mrdn;
        CFBundleExecutable = meridian;
        CFBundleIconFile = "meridian.icns";
        LSMinimumSystemVersion = "$MACOSX_DEPLOYMENT_TARGET";
        NSHighResolutionCapable = YES;
    }
EOF

    echo "Copying data files..."
    rsync -Ca ./res "$destination/Meridian.app/Contents/"
    rsync -Ca ./script "$destination/Meridian.app/Contents/"
    mkdir -p "$destination/Meridian.app/Contents/engine/lib/phx"
    rsync -Ca ./engine/lib/phx/script "$destination/Meridian.app/Contents/engine/lib/phx"

    echo "Copying binary..."
    cp -a "${destination}/meridian${binsuffix}" "$destination/Meridian.app/Contents/MacOS/meridian"

    echo "Copying dynamic libraries..."
    cp -a "${destination}/${libprefix}phx${libsuffix}" "$destination/Meridian.app/Contents/MacOS/${libprefix}phx${libsuffix}"

    # No separate strip step: the release profile already strips symbols, and
    # editing a linked arm64 binary afterwards can invalidate the ad-hoc
    # signature the linker gave it; Apple Silicon refuses to run unsigned code.
    #
    # Sign inside-out ad hoc (no developer identity): sign libphx.dylib and the
    # executable first, then seal the bundle so both architectures (when built
    # universally) and all resources form one valid signature.
    echo "Signing app bundle (ad hoc)..."
    codesign --force --sign - "$destination/Meridian.app/Contents/MacOS/${libprefix}phx${libsuffix}"
    codesign --force --sign - "$destination/Meridian.app/Contents/MacOS/meridian"
    codesign --force --sign - "$destination/Meridian.app"
    codesign --verify --deep --strict "$destination/Meridian.app"
}
