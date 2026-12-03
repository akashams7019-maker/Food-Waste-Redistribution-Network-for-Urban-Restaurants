
importScripts(
  'https://www.gstatic.com/firebasejs/10.13.2/firebase-app-compat.js'
);

importScripts(
  'https://www.gstatic.com/firebasejs/10.13.2/firebase-messaging-compat.js'
);

firebase.initializeApp({
  apiKey: 'YOUR_FIREBASE_WEB_API_KEY',
  authDomain: 'food-rescue-3b55b.firebaseapp.com',
  projectId: 'food-rescue-3b55b',
  storageBucket: 'food-rescue-3b55b.firebasestorage.app',
  messagingSenderId: '409969892221',
  appId: '1:409969892221:web:020c9325edba64c274ca14'
});

const messaging = firebase.messaging();

messaging.onBackgroundMessage((payload) => {
  const title = payload.notification?.title || 'Food Rescue';

  self.registration.showNotification(title, {
    body: payload.notification?.body || 'You have a new notification.',
    icon: '/icons/Icon-192.png'
  });
});
