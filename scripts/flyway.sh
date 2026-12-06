#!/bin/sh

set -e

# Usage:
# bash scripts/flyway.sh param1
# * param1: flyway command (Migrate|Clean|...)

PROPERTY_FILE=./account-service/src/main/resources/secret.yaml

getProperty() {
   awk -v key="$1" '
      index($0, key ":") == 1 {
         sub(/^[^:]*:[ \t]*/, ""); sub(/\r$/, "")
         print; found = 1; exit
      }
      END { if (!found) exit 1 }
   ' "$PROPERTY_FILE"
}

DB_USER=$(getProperty "spring.datasource.username")
PASSWORD=$(getProperty "spring.datasource.password")
URL=$(getProperty "spring.datasource.url")
LOCATION="classpath:db/migration/account"

rm -rf ./account-service/build/resources/main/db
cp -r ./account-service/src/main/resources/db ./account-service/build/resources/main
./gradlew -p account-service flyway$1 "-i" "-Dflyway.user=$DB_USER" "-Dflyway.password=$PASSWORD" "-Dflyway.url=$URL" "-Dflyway.locations=$LOCATION" "-Dflyway.schemas=db1_account"
# read -p "Press enter to continue"
