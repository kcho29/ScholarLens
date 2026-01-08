/**
 * SpoilerToggle - Toggle switch for spoiler protection mode
 */
import { Shield, ShieldOff } from 'lucide-react';
import { useApp } from '../../contexts/AppContext';

export default function SpoilerToggle() {
    const { state, actions } = useApp();
    const isActive = state.settings.spoilerMode;

    return (
        <div className="spoiler-toggle">
            <div className="spoiler-label">
                {isActive ? (
                    <Shield size={16} style={{ color: 'var(--color-accent-light)' }} />
                ) : (
                    <ShieldOff size={16} style={{ color: 'var(--color-text-muted)' }} />
                )}
                <span>Spoiler Guard</span>
            </div>
            <button
                className={`toggle-switch ${isActive ? 'active' : ''}`}
                onClick={() => actions.setSettings({ spoilerMode: !isActive })}
                aria-label={isActive ? 'Disable Spoiler Guard' : 'Enable Spoiler Guard'}
            />
        </div>
    );
}
