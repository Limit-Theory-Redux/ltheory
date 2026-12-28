# Write the license texts of the libraries in the binaries to the file $1.
function write_third_party_licenses {
    local python
    for python in python3 python; do
        if "$python" -c 'import sys; sys.exit(sys.version_info < (3, 10))' 2> /dev/null; then
            "$python" tools/licenses/third_party_licenses.py "$1"
            return
        fi
    done
    echo "--licenses needs Python 3.10 or newer"
    return 1
}

# Put DXC, Microsoft's shader compiler for DX12 (Windows x64), in the folder $1, with its licenses.
function add_dxc {
    local url="https://github.com/microsoft/DirectXShaderCompiler/releases/download/v1.9.2609/dxc_2026_09_29.zip"
    local sha256="ad31b1fc8443175d204f77a611fdb3ef2ec42759bdc2f1167368de24a4a7e7f1"
    local zip
    zip="target/dxc/$(basename "$url")"
    if [[ ! -f "$zip" ]]; then
        echo "Downloading $url"
        mkdir -p target/dxc
        curl --fail --location --silent --show-error --output "$zip" "$url"
    fi
    if ! echo "$sha256  $zip" | sha256sum --check --quiet; then
        rm -f "$zip"
        echo "The download of DXC is not the file it should be."
        return 1
    fi
    # Windows' own tar reads zips. Git Bash's tar does not, and not every Git Bash has unzip.
    local tar="$SYSTEMROOT/System32/tar.exe"
    "$tar" -xf "$zip" -C "$1" --strip-components 2 "bin/x64/dxcompiler.dll"
    "$tar" -xOf "$zip" "LICEN*.txt" > "$1/DXC_LICENSES.txt"
}

# Create a macOS app bundle in the 'bin' directory from the binaries there. This also works on Linux.
function create_app_bundle {
    echo "Creating app bundle './bin/Limit Theory Redux.app'"

    local destination version
    destination="bin"
    version="${GAME_VERSION:-$PHX_VERSION}"

    mkdir "$destination/Limit Theory Redux.app/"
    mkdir "$destination/Limit Theory Redux.app/Contents/"
    mkdir "$destination/Limit Theory Redux.app/Contents/Resources/"
    mkdir "$destination/Limit Theory Redux.app/Contents/MacOS/"
    cp "res/images/LTR-Icon.icns" "$destination/Limit Theory Redux.app/Contents/Resources/ltr.icns"

    cat > "$destination/Limit Theory Redux.app/Contents/Info.plist" << EOF
    {
        CFBundleName = "Limit Theory Redux";
        CFBundleDisplayName = "Limit Theory Redux";
        CFBundleIdentifier = "org.LimitTheoryRedux.LimitTheoryRedux";
        CFBundleVersion = "$version";
        CFBundleShortVersionString = "$version";
        CFBundleInfoDictionaryVersion = "6.0";
        CFBundlePackageType = APPL;
        CFBundleSignature = ltrr;
        CFBundleExecutable = ltr;
        CFBundleIconFile = "ltr.icns";
    }
EOF

    echo "Copying data files..."
    rsync -Ca ./res "$destination/Limit Theory Redux.app/Contents/"
    rsync -Ca ./script "$destination/Limit Theory Redux.app/Contents/"
    mkdir -p "$destination/Limit Theory Redux.app/Contents/engine/lib/phx"
    rsync -Ca ./engine/lib/phx/script "$destination/Limit Theory Redux.app/Contents/engine/lib/phx"

    echo "Copying licenses..."
    mkdir "$destination/Limit Theory Redux.app/Contents/Resources/Licenses/"
    cp LICENSE-APACHE-2.0 LICENSE-MIT UNLICENSE-ORIGINAL.txt NOTICE "$destination/Limit Theory Redux.app/Contents/Resources/Licenses/"
    if [[ -f "$destination/THIRD_PARTY_LICENSES.txt" ]]; then
        cp "$destination/THIRD_PARTY_LICENSES.txt" "$destination/Limit Theory Redux.app/Contents/Resources/Licenses/"
    fi

    echo "Copying binary..."
    cp -a "$destination/ltr" "$destination/Limit Theory Redux.app/Contents/MacOS/ltr"

    echo "Copying dynamic libraries..."
    cp "$destination/libphx.dylib" "$destination/Limit Theory Redux.app/Contents/MacOS/libphx.dylib"
}
