#ifndef SRC_NODE_MOBILE_VERSION_H_
#define SRC_NODE_MOBILE_VERSION_H_

// node-android build identity, reported as process.versions.mobile.
//
// process.version stays exactly the upstream Node.js version. The mobile key
// adds "-<revision>", where the revision counts node-android builds of the
// same upstream version. Raise NODE_ANDROID_REVISION when a change to the
// patches or the build changes the library without a new upstream tag; reset
// it to 1 when upstream-base.txt moves to a new tag.

#include "node_version.h"

#define NODE_ANDROID_REVISION 1

#define NODE_MOBILE_VERSION_STRING \
  NODE_VERSION_STRING "-" NODE_STRINGIFY(NODE_ANDROID_REVISION)

#endif  // SRC_NODE_MOBILE_VERSION_H_
