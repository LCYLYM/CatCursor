#!/usr/bin/env python3
"""Optional offline gallery test. Maintainer dependencies: Python + Playwright + Chromium.
This does not test the native Mac app and is not part of the Mac build dependency chain.
"""
from pathlib import Path
import json,os,shutil
from playwright.sync_api import sync_playwright
ROOT=Path(__file__).resolve().parents[1]

def main():
    errors=[]
    with sync_playwright() as x:
        executable=os.environ.get('BROWSER_EXECUTABLE') or shutil.which('chromium')
        options={'headless':True,'args':['--no-sandbox']}
        if executable:options['executable_path']=executable
        browser=x.chromium.launch(**options)
        page=browser.new_page(viewport={'width':1360,'height':1040},device_scale_factor=1)
        page.on('pageerror',lambda e:errors.append(str(e)))
        page.set_content((ROOT/'素材动画预览.html').read_text(encoding='utf-8'));page.wait_for_timeout(650)
        assert page.locator('button.role').count()==17
        assert '普通选择' in page.locator('#name').inner_text()
        a=page.locator('#frame').inner_text();page.wait_for_timeout(450);b=page.locator('#frame').inner_text();assert a!=b
        page.locator('#mode').select_option('full');page.wait_for_timeout(200);assert '206' in page.locator('#frame').inner_text()
        page.locator('#pause').click();page.locator('#scrub').fill('205');page.locator('#scrub').dispatch_event('input');page.wait_for_timeout(100);assert '206 / 206' in page.locator('#frame').inner_text()
        page.locator('[data-id="person"]').click();page.wait_for_timeout(100);assert '没有通用' in page.locator('#mapping').inner_text()
        page.locator('[data-id="normal"]').click();page.locator('#mode').select_option('compatible');page.wait_for_timeout(100)
        out=ROOT/'build/gallery-tests';out.mkdir(parents=True,exist_ok=True)
        page.screenshot(path=str(out/'desktop.png'),full_page=True)
        for role in page.locator('button.role').all():
            role.click()
            for mode in ['compatible','full','static']:
                page.locator('#mode').select_option(mode)
                page.wait_for_function('image.complete && image.naturalWidth===64')
        page.set_viewport_size({'width':390,'height':844});page.screenshot(path=str(out/'mobile.png'),full_page=True)
        assert page.evaluate('document.documentElement.scrollWidth <= window.innerWidth')
        assert not errors,errors
        result={'ok':True,'browser':'Chromium / Playwright','loadingMethod':'set_content from local embedded HTML (file URL navigation is restricted in this sandbox)','rolesTested':17,'modeSelectionsTested':51,'tests':['17 cards','animation advances','206-frame selection','last-frame scrubbing','unmapped role notice','all 51 embedded sheets load','mobile no horizontal overflow','no JavaScript page errors'],'errors':errors,'notice':'Only the offline HTML gallery was tested; this is NOT a native macOS application test.'}
        (out/'gallery-tests.json').write_text(json.dumps(result,ensure_ascii=False,indent=2)+'\n')
        print(json.dumps(result,ensure_ascii=False,indent=2));browser.close()
if __name__=='__main__':main()
