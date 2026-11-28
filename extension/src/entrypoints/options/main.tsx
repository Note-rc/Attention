import '@/ui/theme.css'
import './options.css'
import { t } from '@/i18n'
import { mount } from '@/ui/mount'
import App from './App'

void mount(<App />, () => `${t('app.name')} · ${t('tab.settings')}`)
