// JNI glue for the smoke test app: run one Node.js instance inside the app
// process, the way an app embeds libnode.so.
#include <jni.h>

#include <fcntl.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

#include <string>
#include <vector>

namespace node {
int Start(int argc, char* argv[]);
}

extern "C" JNIEXPORT jint JNICALL
Java_nodeandroid_smoke_NodeRunner_start(JNIEnv* env, jclass,
                                        jobjectArray jargs,
                                        jstring jlog_path,
                                        jstring jtmp_dir) {
  // stdout and stderr of an app process go nowhere; send them to a file the
  // test reads back.
  const char* log_path = env->GetStringUTFChars(jlog_path, nullptr);
  int fd = open(log_path, O_WRONLY | O_CREAT | O_TRUNC, 0600);
  env->ReleaseStringUTFChars(jlog_path, log_path);
  if (fd < 0) return -100;
  dup2(fd, STDOUT_FILENO);
  dup2(fd, STDERR_FILENO);
  close(fd);

  const char* tmp_dir = env->GetStringUTFChars(jtmp_dir, nullptr);
  setenv("TMPDIR", tmp_dir, 1);
  env->ReleaseStringUTFChars(jtmp_dir, tmp_dir);

  // libuv expects the argv strings to sit next to each other in one block.
  jsize argc = env->GetArrayLength(jargs);
  std::vector<std::string> args;
  size_t total = 0;
  for (jsize i = 0; i < argc; i++) {
    auto js = static_cast<jstring>(env->GetObjectArrayElement(jargs, i));
    const char* s = env->GetStringUTFChars(js, nullptr);
    args.emplace_back(s);
    env->ReleaseStringUTFChars(js, s);
    env->DeleteLocalRef(js);
    total += args.back().size() + 1;
  }
  char* block = static_cast<char*>(calloc(total, 1));
  std::vector<char*> argv;
  char* p = block;
  for (const auto& a : args) {
    memcpy(p, a.c_str(), a.size() + 1);
    argv.push_back(p);
    p += a.size() + 1;
  }
  argv.push_back(nullptr);

  int rc = node::Start(argc, argv.data());
  fflush(stdout);
  fflush(stderr);
  return rc;
}
