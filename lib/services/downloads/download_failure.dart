// What a failed download tells the listener: why, and whether it will be tried
// again by itself.

import 'chunked_downloader.dart';

String downloadFailure(String name, Object error, {required bool retries}) {
  if (error is DownloadHttpException) {
    return switch (error.status) {
      403 || 410 || 451 => 'Could not download $name: YouTube refused it',
      404 => 'Could not download $name: it is no longer there',
      429 => '$name is waiting: too many downloads at once',
      >= 500 => '$name is waiting: YouTube is not answering',
      _ => 'Could not download $name',
    };
  }
  return retries
      ? '$name is waiting for a better connection'
      : 'Could not download $name. Tap Download to try again.';
}
