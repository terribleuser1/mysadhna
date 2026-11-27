// My Sadhna Firebase Cloud Messaging service worker.
// This file is served from the web root as /firebase-messaging-sw.js.
// Firebase Web configuration values are public app identifiers, not secrets.

importScripts('https://www.gstatic.com/firebasejs/13.2.0/firebase-app-compat.js');
importScripts('https://www.gstatic.com/firebasejs/13.2.0/firebase-messaging-compat.js');

firebase.initializeApp({
  apiKey: 'AIzaSyDYmtz2WAFAh813QgOIXCfVqs_HrZhvK6w',
  authDomain: 'my-sadhna1.firebaseapp.com',
  projectId: 'my-sadhna1',
  storageBucket: 'my-sadhna1.firebasestorage.app',
  messagingSenderId: '475101859574',
  appId: '1:475101859574:web:1d5a6562c35504944c66d7',
  measurementId: 'G-03DTRWE875',
});

const messaging = firebase.messaging();

// FCM automatically displays payloads that contain a `notification` object.
// For data-only messages, display a notification here instead.
messaging.onBackgroundMessage((payload) => {
  if (payload.notification) {
    return;
  }

  const data = payload.data || {};
  const title = data.title || 'My Sadhna';
  const options = {
    body: data.body || 'You have a new announcement.',
    icon: '/icons/Icon-192.png',
    badge: '/icons/Icon-192.png',
    data: {
      url: data.url || data.link || '/',
    },
  };

  return self.registration.showNotification(title, options);
});

self.addEventListener('notificationclick', (event) => {
  event.notification.close();

  const notificationData = event.notification.data || {};
  const fcmMessage = notificationData.FCM_MSG || {};
  const fcmData = fcmMessage.data || {};
  const target = notificationData.url || fcmData.url || fcmData.link || '/';
  const targetUrl = new URL(target, self.location.origin).href;

  event.waitUntil(
    self.clients.matchAll({ type: 'window', includeUncontrolled: true }).then((clients) => {
      for (const client of clients) {
        if (client.url === targetUrl && 'focus' in client) {
          return client.focus();
        }
      }

      for (const client of clients) {
        if ('focus' in client) {
          client.navigate(targetUrl);
          return client.focus();
        }
      }

      return self.clients.openWindow(targetUrl);
    }),
  );
});
