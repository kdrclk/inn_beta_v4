# Cloud Bridge Deployment Guide

Since `bridge.py` communicates entirely over MQTT (HiveMQ) and Firebase, you can run it on ANY server (cloud or local) without needing a physical connection to the Gateway.

## Prerequisites
1.  **A Cloud Server:** (Options: DigitalOcean Droplet, AWS EC2, Google Cloud Compute, or even Replit/Heroku).
2.  **Files to Upload:**
    *   `bridge.py`
    *   `requirements.txt`
    *   `.env` (Make sure it has your HiveMQ and Firebase details)
    *   `firebase-service-account.json` (Your Key File)

## Installation Steps (Generic Linux/VPS)

1.  **Upload the files** to a folder (e.g., `/opt/inn_bridge`).
2.  **Install Python 3** (if not installed).
3.  **Install Dependencies:**
    ```bash
    pip3 install -r requirements.txt
    ```
4.  **Test Run:**
    ```bash
    python3 bridge.py
    ```
    (You should see "Connected to MQTT Broker" logs).

## Running in Background (Systemd Service)
To keep it running after you close the terminal or restart the server:

1.  Create a service file:
    ```bash
    sudo nano /etc/systemd/system/inn_bridge.service
    ```

2.  Paste this content (adjust paths as needed):
    ```ini
    [Unit]
    Description=INN IoT Bridge Service
    After=network.target

    [Service]
    User=root
    WorkingDirectory=/opt/inn_bridge
    ExecStart=/usr/bin/python3 /opt/inn_bridge/bridge.py
    Restart=always

    [Install]
    WantedBy=multi-user.target
    ```

3.  Enable and Start:
    ```bash
    sudo systemctl enable inn_bridge
    sudo systemctl start inn_bridge
    ```

4.  Check Status:
    ```bash
    sudo systemctl status inn_bridge
    ```

## Important Note
Since you are using a **Free HiveMQ** and **Firebase**, ensure your Cloud Server's IP is not blocked/limited, but generally, it works fine.
