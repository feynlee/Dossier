#!/bin/sh
# Builds native.swift with the extension's own sources, on Linux with a Swift toolchain. The stand-ins for
# Apple's frameworks become modules of the same names. Usage: build.sh <output folder>, from the repo root.
set -e
out=$1; here=Tools/safari
mkdir -p "$out"
for module in LocalAuthentication SafariServices os; do
    swiftc -emit-module -emit-library -static -parse-as-library -module-name $module -o "$out/lib$module.a" -emit-module-path "$out/$module.swiftmodule" $here/stubs/$module.swift
done
swiftc -swift-version 5 -default-isolation MainActor -enable-upcoming-feature NonisolatedNonsendingByDefault -parse-as-library \
    -I "$out" -L "$out" -lLocalAuthentication -lSafariServices -los -o "$out/native" \
    $here/native.swift DossierTests/SamplePerson.swift DossierSafari/SafariWebExtensionHandler.swift \
    Dossier/Forms/FormCatalogCore.swift Dossier/Forms/FormMatching.swift Dossier/Forms/FormField.swift \
    Dossier/Shared/FormEntry.swift Dossier/Shared/SafariSharing.swift Dossier/Models/Relation.swift Dossier/Parsing/SimpleDate.swift
