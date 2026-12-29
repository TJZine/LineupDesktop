#!/usr/bin/env python3
"""Verify the committed Gradle 9.9.4 wrapper against upstream release bytes."""
import hashlib
from pathlib import Path
import sys

# gradlew scripts from gradle/gradle v9.9.4. JAR digest is published at
# https://services.gradle.org/distributions/gradle-9.9.4-wrapper.jar.sha256
HASHES = {
    'gradlew': 'e01b5c97892572c82405c02b96a3382379100e7d825ce7c48883d95c26928750',
    'gradlew.bat': 'ad2fac6060c5b929bed15d428e09483e52747d0120874346861ad4ec324af64c',
    # Project distribution URL/checksum pin, including all properties bytes.
    'gradle/wrapper/gradle-wrapper.properties': 'fbc3fa14e04675784739df27e01cef98cc95d89a7073027b031871ea13334026',
    'gradle/wrapper/gradle-wrapper.jar': '621008afc4f5d59357fcf06ffa644dd5aade5e091bdc363742710445f73cdaf8',
}

def check(root):
    for name, expected in HASHES.items():
        if hashlib.sha256((root / name).read_bytes()).hexdigest() != expected:
            raise ValueError(f'Official Gradle wrapper mismatch: {name}')

if __name__ == '__main__':
    try:
        check(Path(__file__).resolve().parents[2] / 'android')
    except (ValueError, OSError) as error:
        sys.exit(str(error))
    print('Official Gradle 9.9.4 wrapper bytes and distribution pin verified.')
