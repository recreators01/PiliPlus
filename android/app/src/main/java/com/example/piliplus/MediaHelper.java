/*
 * Copyright 2018 The Android Open Source Project
 *
 * Licensed under the Apache License, Version 2.0 (the "License");
 * you may not use this file except in compliance with the License.
 * You may obtain a copy of the License at
 *
 *      http://www.apache.org/licenses/LICENSE-2.0
 *
 * Unless required by applicable law or agreed to in writing, software
 * distributed under the License is distributed on an "AS IS" BASIS,
 * WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
 * See the License for the specific language governing permissions and
 * limitations under the License.
 */

package com.example.piliplus;

import android.app.PendingIntent;
import android.app.RemoteAction;
import android.content.Context;
import android.content.Intent;
import android.graphics.drawable.Icon;
import android.view.KeyEvent;
import androidx.annotation.DrawableRes;
import androidx.annotation.NonNull;

import com.ryanheise.audioservice.AudioService;

class MediaHelper {
    private static @NonNull Intent getIntent(@NonNull Context context) {
        return new Intent(context, com.ryanheise.audioservice.MediaButtonReceiver.class);
    }

    static RemoteAction getRemoteAction(Context context, @DrawableRes int resId, String title, int keyCode) {
        return createRemoteAction(
                context,
                resId,
                title,
                buildMediaButtonPendingIntent(context, keyCode)
        );
    }

    static RemoteAction getCustomRemoteAction(Context context, @DrawableRes int resId, int code, @NonNull String title) {
        return createRemoteAction(
                context,
                resId,
                title,
                buildCustomActionPendingIntent(context, code, title)
        );
    }

    private static RemoteAction createRemoteAction(Context context, @DrawableRes int resId, String title, PendingIntent intent) {
        return new RemoteAction(
                Icon.createWithResource(context, resId),
                title,
                title,
                intent
        );
    }

    static @NonNull PendingIntent buildCustomActionPendingIntent(@NonNull Context context, int code, String customAction) {
        Intent intent = getIntent(context);
        intent.setAction(AudioService.NOTIFICATION_CUSTOM_ACTION);
        intent.putExtra(AudioService.NOTIFICATION_CUSTOM_ACTION_NAME, customAction);
        intent.addFlags(Intent.FLAG_RECEIVER_FOREGROUND);
        return PendingIntent.getBroadcast(context, code, intent, PendingIntent.FLAG_MUTABLE);
    }

    private static PendingIntent buildMediaButtonPendingIntent(Context context, int keyCode) {
        Intent intent = getIntent(context);
        intent.setAction(Intent.ACTION_MEDIA_BUTTON);
        intent.putExtra(Intent.EXTRA_KEY_EVENT, new KeyEvent(KeyEvent.ACTION_DOWN, keyCode));
        intent.addFlags(Intent.FLAG_RECEIVER_FOREGROUND);
        return PendingIntent.getBroadcast(context, keyCode, intent, PendingIntent.FLAG_MUTABLE);
    }
}
