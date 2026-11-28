import '@/ui/theme.css'
import { t } from '@/i18n'
import { mount } from '@/ui/mount'
import App from './App'

void mount(<App />, () => `${t('blocked.pageTitle')} · ${t('app.name')}`)
