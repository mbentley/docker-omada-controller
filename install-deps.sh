#!/usr/bin/env bash

set -e

# omada controller dependency installer script for version 5.x and 6.x

# set default variables
ARCH="${ARCH:-}"
NO_MONGODB="${NO_MONGODB:-false}"

# major.minor version of the omada controller (written by install-omada.sh)
OMADA_MAJOR_MINOR_VER="$(cat /omada-major-minor-ver.txt)"
OMADA_MAJOR_VER="$(echo "${OMADA_MAJOR_MINOR_VER}" | awk -F '.' '{print $1}')"

# make sure we were able to figure out these env vars
if [ -z "${OMADA_MAJOR_VER}" ] || [ -z "${OMADA_MAJOR_MINOR_VER}" ]
then
  echo "ERROR: one of the following variables wasn't populated:"
  echo "  OMADA_MAJOR_VER=\"${OMADA_MAJOR_VER}\""
  echo "  OMADA_MAJOR_MINOR_VER=\"${OMADA_MAJOR_MINOR_VER}\""
  exit 1
fi

# install wget
export DEBIAN_FRONTEND=noninteractive
apt-get update
apt-get install --no-install-recommends -y ca-certificates wget

# for armv7l, force the creation of the ssl cert hashes (see https://stackoverflow.com/questions/70767396/docker-certificate-error-when-building-for-arm-v7-platform)
if [ "${ARCH}" = "armv7l" ]
then
  for i in /etc/ssl/certs/*.pem; do HASH=$(openssl x509 -hash -noout -in "${i}"); ln -sfv "$(basename "${i}")" "/etc/ssl/certs/${HASH}.0"; done
fi

# function to exit on error w/message
die() { echo -e "$@" 2>&1; exit 1; }

echo "**** Selecting packages based on the architecture and version ****"
# common package dependencies
PKGS=(
  gosu
  libharfbuzz0b
  libfontconfig1
  net-tools
  tzdata
  wget
)

# add specific package for mongodb
case "${NO_MONGODB}" in
  true)
    # do not include mongodb
    ;;
  *)
    # include mongodb
    case "${ARCH}" in
      amd64|arm64|"")
        # check to see if we are installing v6
        case "${OMADA_MAJOR_VER}" in
          6)
            # install gnupg
            apt-get install --no-install-recommends -y gnupg

            # download & install public key
            wget -q -O - https://www.mongodb.org/static/pgp/server-8.0.asc | gpg -o /etc/apt/keyrings/mongodb-server-8.0.gpg --dearmor

            # add repo
            echo "deb [arch=${ARCH} signed-by=/etc/apt/keyrings/mongodb-server-8.0.gpg] https://repo.mongodb.org/apt/ubuntu $(eval "$(grep '^VERSION_CODENAME=' /etc/os-release)"; echo "${VERSION_CODENAME}")/mongodb-org/8.0 multiverse" | tee /etc/apt/sources.list.d/mongodb-org-8.0.list

            # update apt sources
            apt-get update

            # add the required packages
            PKGS+=( mongodb-org-server )
            ;;
          *)
          # not v6; use the package from the ubuntu repo
          PKGS+=( mongodb-server-core )
            ;;
        esac
        ;;
      armv7l)
        PKGS+=( mongodb )
        ;;
      *)
        die "${ARCH}: unsupported ARCH"
        ;;
    esac
    ;;
esac

# add specific package for openjdk
case "${ARCH}:${NO_MONGODB}" in
  amd64:*|arm64:*|armv7l:true|"":*)
    # use openjdk-17 for v5.4 and above; all others use openjdk-8
    case "${OMADA_MAJOR_VER}" in
      5)
        # pick specific package based on the major.minor version
        case "${OMADA_MAJOR_MINOR_VER}" in
          5.0|5.1|5.3)
            # 5.0 to 5.3 all use openjdk-8
            PKGS+=( openjdk-8-jre-headless )
            ;;
          *)
            # starting with 5.4, OpenJDK 17 is supported; we will use OpenJ9 if present or OpenJDK 17 if not
            if [ "$(. /opt/java/openjdk/release >/dev/null 2>&1; echo "${JVM_VARIANT}")" = "Openj9" ]
            then
              # we found OpenJ9; assume we want to use that
              echo "INFO: OpenJ9 was found; using that instead of OpenJDK 17!"
            else
              # OpenJ9 not found; assume we need to use OpenJDK 17
              echo "INFO: OpenJ9 was NOT found; using adding OpenJDK 17 to the list of packages to install"
              PKGS+=( openjdk-17-jre-headless )
            fi
            ;;
        esac
        ;;
      6)
        # starting with 6.3, Spring Boot >= 3.5.5 supports OpenJDK 25; 6.0-6.2 should use OpenJDK 17 due to the Spring Boot versions used
        if [ "${OMADA_MAJOR_MINOR_VER#*.}" -ge 3 ]
        then
          JDK_PKG="openjdk-25-jre-headless"
        else
          JDK_PKG="openjdk-17-jre-headless"
        fi

        # we will use OpenJ9 if present or the selected OpenJDK package if not
        if [ "$(. /opt/java/openjdk/release >/dev/null 2>&1; echo "${JVM_VARIANT}")" = "Openj9" ]
        then
          # we found OpenJ9; assume we want to use that
          echo "INFO: OpenJ9 was found; using that instead of ${JDK_PKG}!"
        else
          # OpenJ9 not found; assume we need to use the selected OpenJDK package
          echo "INFO: OpenJ9 was NOT found; using adding ${JDK_PKG} to the list of packages to install"
          PKGS+=( "${JDK_PKG}" )
        fi
        ;;
      *)
        # all other versions, use openjdk-8
        PKGS+=( openjdk-8-jre-headless )
        ;;
    esac
    ;;
  armv7l:false)
    # always use openjdk-8 for armv7l
    PKGS+=( openjdk-8-jre-headless )
    ;;
  *)
    die "${ARCH}: unsupported ARCH"
    ;;
esac

# output variables/selections
echo "ARCH=\"${ARCH}\""
echo "OMADA_MAJOR_VER=\"${OMADA_MAJOR_VER}\""
echo "OMADA_MAJOR_MINOR_VER=\"${OMADA_MAJOR_MINOR_VER}\""
echo "PKGS=( ${PKGS[*]} )"

echo "**** Install Dependencies ****"
apt-get install --no-install-recommends -y "${PKGS[@]}"

# the bin/mongod symlink (created by install-omada.sh) points to /usr/bin/mongod; make sure it exists
if [ "${NO_MONGODB}" != "true" ] && [ ! -x /usr/bin/mongod ]
then
  die "ERROR: /usr/bin/mongod not found; bin/mongod would be a broken symlink"
fi

# remove directories that we will not use, if present
for DIR in /var/lib/mongodb /var/log/mongodb
do
  if [ -d "${DIR}" ]
  then
    rm -rvf "${DIR}"
  fi
done

echo "**** Cleanup ****"
rm -rf /tmp/* /var/lib/apt/lists/*
