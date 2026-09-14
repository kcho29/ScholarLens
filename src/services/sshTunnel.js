/**
 * SSH Tunnel Service — frontend client for the Vite dev server tunnel API
 */

export async function connectTunnel({ sshHost, sshUser, sshPort, sshKeyPath, sshRemotePort, sshLocalPort }) {
    const res = await fetch('/api/ssh-tunnel/connect', {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({
            host: sshHost,
            user: sshUser,
            sshPort,
            keyPath: sshKeyPath,
            remotePort: sshRemotePort,
            localPort: sshLocalPort,
        }),
    });
    return res.json();
}

export async function disconnectTunnel() {
    const res = await fetch('/api/ssh-tunnel/disconnect', { method: 'POST' });
    return res.json();
}

export async function getTunnelStatus() {
    try {
        const res = await fetch('/api/ssh-tunnel/status');
        return res.json();
    } catch {
        return { connected: false, error: 'Tunnel API unavailable' };
    }
}

export function isDevMode() {
    return import.meta.env.DEV;
}
