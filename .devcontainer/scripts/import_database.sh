#!/bin/bash
# Imports an existing Magento database from Wasabi. Called by start.sh when INSTALL_MAGENTO=NO.
# Does nothing if WASABI_STAGING_DB is not set, or if the database already has tables.
#
# Uses these Codespaces secrets:
#   WASABI_AUTH_KEY, WASABI_AUTH_SECRET  Wasabi login (download access is enough)
#   WASABI_REGION                        e.g. eu-west-1
#   WASABI_BUCKET                        e.g. clients.example
#   WASABI_STAGING_DB                    file name in the bucket, e.g. staging.example.sql.gz
#   STAGING_BASE_URL                     the site address stored in that database, e.g. https://staging.example.com/

set -euo pipefail

if [ -z "${WASABI_STAGING_DB:-}" ]; then
  echo "WASABI_STAGING_DB is not set, skipping the database import."
  exit 0
fi

DB_NAME="magento2"
SITE_HOST="${CODESPACE_NAME}-8080.app.github.dev"
SITE_URL="https://${SITE_HOST}/"

db() {
  MYSQL_PWD="${MYSQL_ROOT_PASSWORD}" mariadb -u root "$@"
}

table_count=$(db -N -e "SELECT COUNT(*) FROM information_schema.tables WHERE table_schema='${DB_NAME}';")
if [ "${table_count}" -gt 0 ]; then
  echo "Database ${DB_NAME} already has ${table_count} tables, skipping import."
  exit 0
fi

for name in WASABI_AUTH_KEY WASABI_AUTH_SECRET WASABI_REGION WASABI_BUCKET STAGING_BASE_URL; do
  if [ -z "${!name:-}" ]; then
    echo "Error: ${name} is not set. Add it as a Codespaces secret, then restart the Codespace."
    exit 1
  fi
done

# https://staging.example.com/ becomes staging.example.com
STAGING_HOST=$(echo "${STAGING_BASE_URL}" | sed -E 's|^https?://||; s|/.*$||')
if ! [[ "${STAGING_HOST}" =~ ^[A-Za-z0-9.-]+$ ]]; then
  echo "Error: STAGING_BASE_URL should look like https://staging.example.com/"
  exit 1
fi

export RCLONE_CONFIG_WASABI_TYPE=s3
export RCLONE_CONFIG_WASABI_PROVIDER=Wasabi
export RCLONE_CONFIG_WASABI_REGION="${WASABI_REGION}"
export RCLONE_CONFIG_WASABI_ENDPOINT="s3.${WASABI_REGION}.wasabisys.com"
export RCLONE_CONFIG_WASABI_ACCESS_KEY_ID="${WASABI_AUTH_KEY}"
export RCLONE_CONFIG_WASABI_SECRET_ACCESS_KEY="${WASABI_AUTH_SECRET}"

# Remove a half-finished import so the next start tries again
trap 'echo "Import failed, removing the incomplete ${DB_NAME} database."; db -e "DROP DATABASE IF EXISTS ${DB_NAME};"' ERR

echo "Importing ${WASABI_STAGING_DB} from Wasabi into ${DB_NAME}..."
db -e "CREATE DATABASE IF NOT EXISTS ${DB_NAME};"

# DEFINER is removed because the database users from the original server do not exist here
rclone cat "wasabi:${WASABI_BUCKET}/${WASABI_STAGING_DB}" \
  | gunzip \
  | LC_ALL=C sed -E '/^(CREATE|\/\*!50(003|013|017|020|106))/ s/DEFINER=`[^`]*`@`[^`]*`//g' \
  | db "${DB_NAME}"

echo "Replacing ${STAGING_HOST} with ${SITE_HOST}, using local search and turning off outgoing email..."
db "${DB_NAME}" <<SQL
UPDATE core_config_data SET value = REPLACE(value, '${STAGING_HOST}', '${SITE_HOST}')
 WHERE value LIKE '%${STAGING_HOST}%';
UPDATE core_config_data SET value = REPLACE(value, 'http://${SITE_HOST}', 'https://${SITE_HOST}')
 WHERE value LIKE '%http://${SITE_HOST}%';

DELETE FROM core_config_data
 WHERE path IN ('web/cookie/cookie_domain', 'admin/url/use_custom', 'admin/url/custom',
                'system/smtp/disable', 'smtp/general/enabled')
    OR path LIKE 'catalog/search/opensearch\\_%';
DELETE FROM core_config_data
 WHERE scope = 'default' AND path IN ('web/unsecure/base_url', 'web/secure/base_url');

INSERT INTO core_config_data (scope, scope_id, path, value) VALUES
  ('default', 0, 'web/unsecure/base_url', '${SITE_URL}'),
  ('default', 0, 'web/secure/base_url', '${SITE_URL}'),
  ('default', 0, 'catalog/search/opensearch_server_hostname', 'localhost'),
  ('default', 0, 'catalog/search/opensearch_server_port', '9200'),
  ('default', 0, 'catalog/search/opensearch_enable_auth', '0'),
  ('default', 0, 'catalog/search/opensearch_index_prefix', 'magento2'),
  ('default', 0, 'catalog/search/opensearch_server_timeout', '15'),
  ('default', 0, 'system/smtp/disable', '1'),
  ('default', 0, 'smtp/general/enabled', '0');

-- Keep the search engine the site already uses, and only set one if there is none
INSERT IGNORE INTO core_config_data (scope, scope_id, path, value) VALUES
  ('default', 0, 'catalog/search/engine', 'opensearch');
SQL

echo "Site addresses now in the database:"
db "${DB_NAME}" -e "SELECT scope, scope_id, path, value FROM core_config_data WHERE path LIKE 'web/%secure/base%url';"

trap - ERR
echo "Database import finished."
